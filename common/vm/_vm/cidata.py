# ----------------------------------------------------------------
# Module: Cloud-Init NoCloud & Windows Unattend ISO Builder
# ----------------------------------------------------------------
"""Template rendering and ISO creation for NoCloud and Windows Unattend."""

from __future__ import annotations

__lazy_modules__ = ["shutil", "subprocess", "tempfile", "time"]

import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from xml.sax.saxutils import escape as xml_escape

from . import defaults, ui

_CLOUD_HEADER = "#" + "cloud-config"


def _host_timezone() -> str:
    """Detect host IANA timezone (TZ, /etc/timezone, /etc/localtime), fallback UTC."""
    import os as _os
    tz = _os.environ.get("TZ", "").strip().lstrip(":")
    if tz and "/" in tz:
        return tz
    tz_file = Path("/etc/timezone")
    if tz_file.is_file():
        val = tz_file.read_text(encoding="utf-8", errors="ignore").strip()
        if val and "/" in val:
            return val
    lt = Path("/etc/localtime")
    if lt.is_symlink():
        target = str(lt.resolve())
        marker = "/zoneinfo/"
        if marker in target:
            val = target.split(marker, 1)[1].strip()
            if val:
                return val
    return "UTC"


def _win_host_path(path: str) -> str:
    """Convert an MSYS2 POSIX path to a Windows path for PowerShell IMAPI2FS."""
    import os as _os

    if _os.name == "nt":
        return path
    cygpath = shutil.which("cygpath")
    if cygpath:
        proc = subprocess.run(
            [cygpath, "-w", path],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            check=False,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            return proc.stdout.strip()
    return path


def _pack_iso_windows_imapi(src: str, out: str, label: str) -> bool:
    """Build an ISO 9660 + Joliet image on Windows via native IMAPI2FS COM API."""
    pwsh = (
        shutil.which("pwsh.exe")
        or shutil.which("pwsh")
        or shutil.which("powershell.exe")
        or shutil.which("powershell")
    )
    if not pwsh:
        return False
    win_src = _win_host_path(src)
    win_out = _win_host_path(out)
    script = (
        "param([string]$SrcDir, [string]$OutIso, [string]$VolLabel)\n"
        "$ErrorActionPreference = 'Stop'\n"
        "$fsi = New-Object -ComObject IMAPI2FS.MsftFileSystemImage\n"
        "$fsi.FileSystemsToCreate = 3\n"
        "$fsi.VolumeName = $VolLabel\n"
        "$fsi.Root.AddTree($SrcDir, $false)\n"
        "$res = $fsi.CreateResultImage()\n"
        "Add-Type -TypeDefinition @'\n"
        "using System;\n"
        "using System.IO;\n"
        "using System.Runtime.InteropServices;\n"
        "using System.Runtime.InteropServices.ComTypes;\n"
        "public static class VmIsoWriter {\n"
        "  public static void Save(object c, string p) {\n"
        "    var s = (IStream)c;\n"
        "    using (var f = File.Create(p)) {\n"
        "      var b = new byte[65536];\n"
        "      var r = Marshal.AllocCoTaskMem(4);\n"
        "      try {\n"
        "        while (true) {\n"
        "          s.Read(b, b.Length, r);\n"
        "          int n = Marshal.ReadInt32(r);\n"
        "          if (n <= 0) break;\n"
        "          f.Write(b, 0, n);\n"
        "        }\n"
        "      } finally { Marshal.FreeCoTaskMem(r); }\n"
        "    }\n"
        "  }\n"
        "}\n"
        "'@\n"
        "[VmIsoWriter]::Save($res.ImageStream, $OutIso)\n"
    )
    with tempfile.TemporaryDirectory() as ps_tmp:
        ps1_path = Path(ps_tmp) / "pack_iso.ps1"
        ps1_path.write_text(script, encoding="utf-8", newline="\n")
        win_ps1 = _win_host_path(str(ps1_path))
        proc = subprocess.run(
            [
                pwsh,
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "Bypass",
                "-File",
                win_ps1,
                win_src,
                win_out,
                label,
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            text=True,
            check=False,
        )
        if proc.returncode != 0 and proc.stderr:
            ui.warn(f"IMAPI2FS ISO build falhou: {proc.stderr.strip().splitlines()[-1]}")
        return proc.returncode == 0


def _lfn_checksum(sfn11: bytes) -> int:
    chk = 0
    for b in sfn11:
        chk = (((chk & 1) << 7) + (chk >> 1) + b) & 0xFF
    return chk


def _make_lfn_entries(name: str, sfn11: bytes) -> bytes:
    import struct as _struct

    chk = _lfn_checksum(sfn11)
    u16 = [ord(c) for c in name] + [0x0000]
    while len(u16) % 13 != 0:
        u16.append(0xFFFF)
    chunks = [u16[i : i + 13] for i in range(0, len(u16), 13)]
    out = bytearray()
    total = len(chunks)
    for idx in range(total - 1, -1, -1):
        seq = (idx + 1) | (0x40 if idx == total - 1 else 0)
        c = chunks[idx]
        n1 = _struct.pack("<5H", *c[0:5])
        n2 = _struct.pack("<6H", *c[5:11])
        n3 = _struct.pack("<2H", *c[11:13])
        out += _struct.pack("<B10sBBB12sH4s", seq, n1, 0x0F, 0, chk, n2, 0, n3)
    return bytes(out)


def pack_vfat(src_dir: str | Path, out_img: str | Path, label: str = "CIDATA") -> bool:
    """Build an 8 MiB FAT16 image with VFAT long filenames (zero external tools)."""
    import struct as _struct

    src_path = Path(src_dir)
    files = {p.name: p.read_bytes() for p in sorted(src_path.iterdir()) if p.is_file()}
    bps, spc, reserved, num_fats, root_entries = 512, 2, 1, 2, 512
    total_sectors, fat_sectors = 16384, 32
    root_sectors = (root_entries * 32) // bps
    data_start = reserved + num_fats * fat_sectors + root_sectors

    img = bytearray(total_sectors * bps)
    lbl11 = label.upper().encode("ascii")[:11].ljust(11, b" ")
    bs = bytearray(bps)
    bs[0:3] = b"\xEB\x3C\x90"
    bs[3:11] = b"MSDOS5.0"
    _struct.pack_into(
        "<HBHBHHBHHHII",
        bs,
        11,
        bps,
        spc,
        reserved,
        num_fats,
        root_entries,
        total_sectors,
        0xF8,
        fat_sectors,
        32,
        64,
        0,
        0,
    )
    bs[36] = 0x80
    bs[38] = 0x29
    _struct.pack_into("<I", bs, 39, 0xC1DA7A01)
    bs[43:54] = lbl11
    bs[54:62] = b"FAT16   "
    bs[510:512] = b"\x55\xAA"
    img[0:bps] = bs

    fat = bytearray(fat_sectors * bps)
    _struct.pack_into("<HH", fat, 0, 0xFFF8, 0xFFFF)
    root_dir = bytearray(root_sectors * bps)
    root_dir[0:11] = lbl11
    root_dir[11] = 0x08
    dir_off, next_cluster, cluster_size = 32, 2, bps * spc

    for idx, (fname, data) in enumerate(files.items(), start=1):
        suffix = f"~{idx}"
        sfn_base = ("".join(ch for ch in fname.upper() if ch.isalnum()) or "FILE")[: max(1, 8 - len(suffix))]
        sfn11 = f"{sfn_base}{suffix}".ljust(8)[:8].encode("ascii") + b"   "
        lfn = _make_lfn_entries(fname, sfn11)
        if dir_off + len(lfn) + 32 > len(root_dir):
            return False
        root_dir[dir_off : dir_off + len(lfn)] = lfn
        dir_off += len(lfn)
        first_cluster = next_cluster if data else 0
        if data:
            n_clusters = (len(data) + cluster_size - 1) // cluster_size
            max_clusters = (total_sectors - data_start) // spc + 2
            if next_cluster + n_clusters > max_clusters:
                return False
            for ci in range(n_clusters):
                cur = next_cluster + ci
                nxt = 0xFFFF if ci == n_clusters - 1 else cur + 1
                _struct.pack_into("<H", fat, cur * 2, nxt)
                sec = data_start + (cur - 2) * spc
                chunk = data[ci * cluster_size : (ci + 1) * cluster_size]
                img[sec * bps : sec * bps + len(chunk)] = chunk
            next_cluster += n_clusters
        entry = _struct.pack(
            "<11sBBBHHHHHHHI", sfn11, 0x20, 0, 0, 0, 0, 0, 0, 0, 0, first_cluster, len(data)
        )
        root_dir[dir_off : dir_off + 32] = entry
        dir_off += 32

    fat1_off = reserved * bps
    fat2_off = (reserved + fat_sectors) * bps
    root_off = (reserved + num_fats * fat_sectors) * bps
    img[fat1_off : fat1_off + len(fat)] = fat
    img[fat2_off : fat2_off + len(fat)] = fat
    img[root_off : root_off + len(root_dir)] = root_dir
    Path(out_img).write_bytes(img)
    return True


def _both_u16(val: int) -> bytes:
    import struct as _struct

    return _struct.pack("<H", val) + _struct.pack(">H", val)


def _both_u32(val: int) -> bytes:
    import struct as _struct

    return _struct.pack("<I", val) + _struct.pack(">I", val)


def _iso_rec(extent: int, size: int, flags: int, ident: bytes, susp: bytes = b"") -> bytes:
    import struct as _struct

    body = bytearray()
    body.append(0)  # extended attribute record length
    body += _both_u32(extent)
    body += _both_u32(size)
    body += b"\x7e\x01\x01\x00\x00\x00\x00"  # 2026-01-01 00:00:00 UTC
    body.append(flags)
    body.append(0)  # file unit size
    body.append(0)  # interleave gap size
    body += _both_u16(1)  # volume sequence number
    body.append(len(ident))
    body += ident
    if len(ident) % 2 == 0:
        body.append(0)
    body += susp
    if len(body) % 2 == 0:
        body.append(0)
    return bytes([len(body) + 1]) + bytes(body)


def _rr_px(mode: int, nlink: int = 1) -> bytes:
    return b"PX\x2c\x01" + _both_u32(mode) + _both_u32(nlink) + _both_u32(0) + _both_u32(0) + _both_u32(0)


def _rr_nm(name: str) -> bytes:
    raw = name.encode("utf-8")
    return bytes([ord("N"), ord("M"), len(raw) + 5, 1, 0]) + raw


def _rr_er() -> bytes:
    ident = b"RRIP_1991A"
    des = b"THE ROCK RIDGE INTERCHANGE PROTOCOL PROVIDES SUPPORT FOR POSIX FILE SYSTEM SEMANTICS"
    src = b"PLEASE CONTACT DISC PUBLISHER FOR SPECIFICATION SOURCE.  SEE PUBLISHER IDENTIFIER IN PRIMARY VOLUME DESCRIPTOR FOR CONTACT INFORMATION."
    er_len = 8 + len(ident) + len(des) + len(src)
    return bytes([ord("E"), ord("R"), er_len, 1, len(ident), len(des), len(src), 1]) + ident + des + src


def _susp_ce(lba: int, length: int) -> bytes:
    return b"CE\x1c\x01" + _both_u32(lba) + _both_u32(0) + _both_u32(length)


def pack_iso_rockridge(src_dir: str | Path, out_iso: str | Path, label: str = "cidata") -> bool:
    """Build an ISO 9660 Level 1 + Rock Ridge (RRIP) image with zero external tools."""
    import struct as _struct

    sec = 2048
    src_path = Path(src_dir)
    files = [(p.name, p.read_bytes()) for p in sorted(src_path.iterdir()) if p.is_file()]
    ce_lba = 21
    er_entry = _rr_er()
    next_lba = 22
    file_entries: list[tuple[str, bytes, int]] = []
    for name, data in files:
        file_entries.append((name, data, next_lba))
        next_lba += max(1, (len(data) + sec - 1) // sec) if data else 0
    total_sectors = max(next_lba, 300)

    root_dir = bytearray()
    sp = b"SP\x07\x01\xbe\xef\x00"
    root_px = _rr_px(0o040755, 2)
    root_ce = _susp_ce(ce_lba, len(er_entry))
    root_rec_base = _iso_rec(20, sec, 0x02, b"\x00")
    root_dir += _iso_rec(20, sec, 0x02, b"\x00", sp + root_px + root_ce)
    root_dir += _iso_rec(20, sec, 0x02, b"\x01", root_px)
    for idx, (name, data, lba) in enumerate(file_entries, start=1):
        base = "".join(ch if ch.isalnum() else "_" for ch in name.upper())[:6] or "FILE"
        ident = f"{base}_{idx}.;1".encode("ascii")
        susp = _rr_px(0o100644, 1) + _rr_nm(name)
        root_dir += _iso_rec(lba if data else 0, len(data), 0x00, ident, susp)
    if len(root_dir) > sec:
        return False

    img = bytearray(total_sectors * sec)
    pvd = bytearray(sec)
    pvd[0] = 1
    pvd[1:6] = b"CD001"
    pvd[6] = 1
    pvd[8:40] = b" " * 32
    vol = label.encode("ascii")[:32].ljust(32, b" ")
    pvd[40:72] = vol
    pvd[80:88] = _both_u32(total_sectors)
    pvd[120:124] = _both_u16(1)
    pvd[124:128] = _both_u16(1)
    pvd[128:132] = _both_u16(sec)
    pvd[132:140] = _both_u32(10)
    _struct.pack_into("<I", pvd, 140, 18)
    _struct.pack_into(">I", pvd, 148, 19)
    pvd[156:156 + len(root_rec_base)] = root_rec_base
    pvd[190:813] = b" " * (813 - 190)
    zero_ts = b"0000000000000000\x00"
    for off in (813, 830, 847, 864):
        pvd[off:off + 17] = zero_ts
    pvd[881] = 1
    img[16 * sec : 17 * sec] = pvd

    vdst = bytearray(sec)
    vdst[0] = 255
    vdst[1:6] = b"CD001"
    vdst[6] = 1
    img[17 * sec : 18 * sec] = vdst

    img[18 * sec : 18 * sec + 10] = _struct.pack("<BBIHBB", 1, 0, 20, 1, 0, 0)
    img[19 * sec : 19 * sec + 10] = _struct.pack(">BBIHBB", 1, 0, 20, 1, 0, 0)
    img[20 * sec : 20 * sec + len(root_dir)] = root_dir
    img[ce_lba * sec : ce_lba * sec + len(er_entry)] = er_entry

    for _, data, lba in file_entries:
        if data:
            img[lba * sec : lba * sec + len(data)] = data
    Path(out_iso).write_bytes(img)
    return True


def pack_iso(src_dir: str | Path, out_iso: str | Path, label: str = "cidata") -> bool:
    """Build an ISO 9660 image from src_dir using the first available host tool."""
    import os as _os

    src = str(src_dir)
    out = str(out_iso)
    candidates = [
        ("xorriso", ["xorriso", "-as", "genisoimage", "-output", out, "-volid", label, "-joliet", "-rock", src]),
        ("genisoimage", ["genisoimage", "-output", out, "-volid", label, "-joliet", "-rock", src]),
        ("mkisofs", ["mkisofs", "-output", out, "-volid", label, "-joliet", "-rock", src]),
        ("makefs", ["makefs", "-t", "cd9660", "-o", f"rockridge,label={label}", out, src]),
        ("hdiutil", ["hdiutil", "makehybrid", "-o", out, "-hfs", "-joliet", "-iso", "-default-volume-name", label, src]),
    ]
    for binary, argv in candidates:
        if shutil.which(binary):
            proc = subprocess.run(
                argv, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False
            )
            out_path = Path(out)
            if proc.returncode == 0 and out_path.is_file() and out_path.stat().st_size > 0:
                return True
            try:
                out_path.unlink(missing_ok=True)
            except OSError:
                pass
    if (
        _os.name == "nt"
        or _os.environ.get("DETECTED_OS") == "windows"
        or _os.environ.get("MSYSTEM")
        or _os.environ.get("OS") == "Windows_NT"
    ):
        if label.upper() == "UNATTEND":
            return _pack_iso_windows_imapi(src, out, label)
    return pack_iso_rockridge(src, out, label)


def _sh_sq(val: str) -> str:
    return val.replace("'", "'\\''")


def render_meta_data(vm_name: str, timestamp: int | None = None) -> str:
    """Render NoCloud meta-data YAML."""
    stamp = int(time.time()) if timestamp is None else timestamp
    return f"instance-id: {vm_name}-{stamp}\nlocal-hostname: {vm_name}\n"


def _elevation_rules(vm_user: str, server: bool) -> tuple[str, str]:
    """Return matching doas and sudoers rule lines for VM_USER.

    Args:
        vm_user: Guest login username.
        server: When True, require password (`persist` and no `NOPASSWD`).

    Returns:
        Tuple `(doas_rule, sudo_rule)`.
    """
    if server:
        return (
            f"permit persist {vm_user} as root",
            f"{vm_user} ALL=(ALL:ALL) ALL",
        )
    return (
        f"permit nopass {vm_user} as root",
        f"{vm_user} ALL=(ALL:ALL) NOPASSWD: ALL",
    )


def _render_alpine_user_data(
    vm_name: str,
    vm_user: str,
    pubkey: str,
    vm_ip: str,
    gw_ip: str,
    server: bool,
) -> str:
    """Render NoCloud user-data tailored to Alpine Linux and OpenRC.

    Args:
        vm_name: Target hostname.
        vm_user: Non-root user created with `/bin/sh` and `wheel` membership.
        pubkey: SSH public key injected for both `vm_user` and `root`.
        vm_ip: Optional static IPv4 address for fallback configuration.
        gw_ip: Optional default gateway IPv4 address.
        server: When True, disable passwordless `doas` and `sudo`.

    Returns:
        Rendered `#cloud-config` YAML string.
    """
    doas_rule, sudo_rule = _elevation_rules(vm_user, server)
    q_user = _sh_sq(vm_user)
    q_key = _sh_sq(pubkey)
    return (
        f"{_CLOUD_HEADER}\n"
        f"hostname: {vm_name}\ntimezone: {_host_timezone()}\n"
        "manage_etc_hosts: true\n"
        "disable_root: false\n"
        "users:\n"
        f"  - name: {vm_user}\n"
        "    groups: wheel\n"
        "    shell: /bin/sh\n"
        "    uid: '1001'\n"
        "    lock_passwd: false\n"
        "    passwd: '*'\n"
        "    ssh_authorized_keys:\n"
        f"      - {pubkey}\n"
        "runcmd:\n"
        f'  - "addgroup \'{q_user}\' wheel > \'/dev/null\' 2>&1 || true"\n'
        f'  - "sed -i -e \'s/^{q_user}:!/{q_user}:*/\' -e \'s/^root:!/root:*/\' /etc/shadow 2> \'/dev/null\' || true"\n'
        '  - "grep -q \'^nameserver \' /etc/resolv.conf 2> \'/dev/null\' || printf \'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n\' > /etc/resolv.conf"\n'
        f'  - "mkdir -p /home/\'{q_user}\'/.ssh && chmod 0700 /home/\'{q_user}\'/.ssh && printf \'%s\\n\' \'{q_key}\' > /home/\'{q_user}\'/.ssh/authorized_keys && chmod 0600 /home/\'{q_user}\'/.ssh/authorized_keys && chown -R \'{q_user}\':\'{q_user}\' /home/\'{q_user}\'/.ssh 2> \'/dev/null\' || true"\n'
        "  - |\n"
        f"    if [ -n '{vm_ip}' ] && [ -n '{gw_ip}' ] && ! ip -4 addr show | grep -q '{vm_ip}/'; then\n"
        '      _if=$(ip -o link show | awk -F\': \' \'$2 != "lo" { sub(/@.*/, "", $2); print $2; exit }\')\n'
        '      if [ -n "${_if}" ]; then\n'
        f"        printf 'auto lo\\niface lo inet loopback\\n\\nauto %s\\niface %s inet static\\n  address %s/24\\n  gateway %s\\n' \"${{_if}}\" \"${{_if}}\" '{vm_ip}' '{gw_ip}' > /etc/network/interfaces\n"
        "        printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf\n"
        "        rc-service networking restart || service networking restart || true\n"
        "      fi\n"
        "    fi\n"
        "  - |\n"
        '    apk update > "/dev/null" 2>&1 || true\n'
        '    apk add --no-cache doas sudo || { apk add --no-cache doas || true; apk add --no-cache sudo || true; }\n'
        '    if command -v doas > "/dev/null" 2>&1; then\n'
        f"      printf '{doas_rule}\\n' > /etc/doas.conf && chmod 0400 /etc/doas.conf\n"
        f"      [ -d /etc/doas.d ] && printf '{doas_rule}\\n' > /etc/doas.d/90-vm.conf && chmod 0400 /etc/doas.d/90-vm.conf || true\n"
        "    fi\n"
        '    if command -v sudo > "/dev/null" 2>&1; then\n'
        f"      mkdir -p /etc/sudoers.d && printf '{sudo_rule}\\n' > /etc/sudoers.d/90-vm-{vm_user} && chmod 0440 /etc/sudoers.d/90-vm-{vm_user}\n"
        "    fi\n"
        f'  - "mkdir -p /root/.ssh && chmod 0700 /root/.ssh && printf \'%s\\\\n\' \'{pubkey}\' > /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys"\n'
        '  - "if grep -q \'^Include /etc/ssh/sshd_config.d\' /etc/ssh/sshd_config 2> \'/dev/null\'; then mkdir -p /etc/ssh/sshd_config.d && printf \'PermitRootLogin prohibit-password\\\\n\' > /etc/ssh/sshd_config.d/00-vm-root-login.conf; else sed -i -E \'s/^#?PermitRootLogin.*/PermitRootLogin prohibit-password/\' /etc/ssh/sshd_config; grep -q \'^PermitRootLogin prohibit-password\' /etc/ssh/sshd_config || printf \'PermitRootLogin prohibit-password\\\\n\' >> /etc/ssh/sshd_config; fi"\n'
        '  - "grep -q \'^AcceptEnv HOST_OS\' /etc/ssh/sshd_config || printf \'AcceptEnv HOST_OS LC_RAW_TTY\\\\n\' >> /etc/ssh/sshd_config"\n'
        '  - "rc-update add sshd default > \'/dev/null\' 2>&1 || true"\n'
        '  - "rc-service sshd restart || rc-service sshd start || service sshd restart || /etc/init.d/sshd start || true"\n'
        '  - "if grep -qi microsoft /sys/class/dmi/id/sys_vendor 2>/dev/null; then apk add --no-cache hvtools >/dev/null 2>&1 && rc-update add hv_kvp_daemon default >/dev/null 2>&1 && rc-service hv_kvp_daemon start >/dev/null 2>&1 || true; fi"\n'
    )


def _render_artix_user_data(
    vm_name: str,
    vm_user: str,
    pubkey: str,
    vm_ip: str,
    gw_ip: str,
    server: bool,
) -> str:
    """Render NoCloud user-data tailored to Artix Linux and OpenRC (systemd-free)."""
    doas_rule, sudo_rule = _elevation_rules(vm_user, server)
    q_user = _sh_sq(vm_user)
    q_key = _sh_sq(pubkey)
    return (
        f"{_CLOUD_HEADER}\n"
        f"hostname: {vm_name}\ntimezone: {_host_timezone()}\n"
        "manage_etc_hosts: true\n"
        "disable_root: false\n"
        "users:\n"
        f"  - name: {vm_user}\n"
        "    groups: wheel\n"
        "    shell: /bin/bash\n"
        "    uid: '1001'\n"
        "    lock_passwd: false\n"
        "    passwd: '*'\n"
        "    ssh_authorized_keys:\n"
        f"      - {pubkey}\n"
        "runcmd:\n"
        f'  - "usermod -aG wheel \'{q_user}\' > \'/dev/null\' 2>&1 || true"\n'
        '  - "grep -q \'^nameserver \' /etc/resolv.conf 2> \'/dev/null\' || printf \'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n\' > /etc/resolv.conf"\n'
        f'  - "mkdir -p /home/\'{q_user}\'/.ssh && chmod 0700 /home/\'{q_user}\'/.ssh && printf \'%s\\n\' \'{q_key}\' > /home/\'{q_user}\'/.ssh/authorized_keys && chmod 0600 /home/\'{q_user}\'/.ssh/authorized_keys && chown -R \'{q_user}\':\'{q_user}\' /home/\'{q_user}\'/.ssh 2> \'/dev/null\' || true"\n'
        "  - |\n"
        f"    if [ -n '{vm_ip}' ] && [ -n '{gw_ip}' ] && ! ip -4 addr show | grep -q '{vm_ip}/'; then\n"
        '      _if=$(ip -o link show | awk -F\': \' \'$2 != "lo" { sub(/@.*/, "", $2); print $2; exit }\')\n'
        '      if [ -n "${_if}" ]; then\n'
        f"        printf 'auto lo\\niface lo inet loopback\\n\\nauto %s\\niface %s inet static\\n  address %s/24\\n  gateway %s\\n' \"${{_if}}\" \"${{_if}}\" '{vm_ip}' '{gw_ip}' > /etc/network/interfaces\n"
        "        printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf\n"
        "        rc-service networking restart || rc-service net.${_if} restart || true\n"
        "      fi\n"
        "    fi\n"
        "  - |\n"
        '    pacman -Sy --noconfirm opendoas sudo || { pacman -Sy --noconfirm opendoas || true; pacman -Sy --noconfirm sudo || true; }\n'
        '    if command -v doas > "/dev/null" 2>&1; then\n'
        f"      printf '{doas_rule}\\n' > /etc/doas.conf && chmod 0400 /etc/doas.conf\n"
        "    fi\n"
        '    if command -v sudo > "/dev/null" 2>&1; then\n'
        f"      mkdir -p /etc/sudoers.d && printf '{sudo_rule}\\n' > /etc/sudoers.d/90-vm-{vm_user} && chmod 0440 /etc/sudoers.d/90-vm-{vm_user}\n"
        "    fi\n"
        f'  - "mkdir -p /root/.ssh && chmod 0700 /root/.ssh && printf \'%s\\\\n\' \'{pubkey}\' > /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys"\n'
        '  - "if grep -q \'^Include /etc/ssh/sshd_config.d\' /etc/ssh/sshd_config 2> \'/dev/null\'; then mkdir -p /etc/ssh/sshd_config.d && printf \'PermitRootLogin prohibit-password\\\\n\' > /etc/ssh/sshd_config.d/00-vm-root-login.conf; else sed -i -E \'s/^#?PermitRootLogin.*/PermitRootLogin prohibit-password/\' /etc/ssh/sshd_config; grep -q \'^PermitRootLogin prohibit-password\' /etc/ssh/sshd_config || printf \'PermitRootLogin prohibit-password\\\\n\' >> /etc/ssh/sshd_config; fi"\n'
        '  - "grep -q \'^AcceptEnv HOST_OS\' /etc/ssh/sshd_config || printf \'AcceptEnv HOST_OS LC_RAW_TTY\\\\n\' >> /etc/ssh/sshd_config"\n'
        '  - "rc-update add sshd default > \'/dev/null\' 2>&1 || true"\n'
        '  - "rc-service sshd restart || rc-service sshd start || true"\n'
        '  - "if grep -qi microsoft /sys/class/dmi/id/sys_vendor 2>/dev/null; then pacman -Sy --noconfirm hyperv-openrc >/dev/null 2>&1 && rc-update add hv_kvp_daemon default >/dev/null 2>&1 && rc-service hv_kvp_daemon start >/dev/null 2>&1 || true; fi"\n'
    )


def _render_devuan_user_data(
    vm_name: str,
    vm_user: str,
    pubkey: str,
    vm_ip: str,
    gw_ip: str,
    server: bool,
) -> str:
    """Render NoCloud user-data tailored to Devuan GNU+Linux and OpenRC (systemd-free)."""
    doas_rule, sudo_rule = _elevation_rules(vm_user, server)
    q_user = _sh_sq(vm_user)
    q_key = _sh_sq(pubkey)
    return (
        f"{_CLOUD_HEADER}\n"
        f"hostname: {vm_name}\ntimezone: {_host_timezone()}\n"
        "manage_etc_hosts: true\n"
        "disable_root: false\n"
        "users:\n"
        f"  - name: {vm_user}\n"
        "    groups: sudo\n"
        "    shell: /bin/bash\n"
        "    uid: '1001'\n"
        "    lock_passwd: false\n"
        "    passwd: '*'\n"
        "    ssh_authorized_keys:\n"
        f"      - {pubkey}\n"
        "runcmd:\n"
        f'  - "usermod -aG sudo \'{q_user}\' > \'/dev/null\' 2>&1 || true"\n'
        '  - "grep -q \'^nameserver \' /etc/resolv.conf 2> \'/dev/null\' || printf \'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n\' > /etc/resolv.conf"\n'
        f'  - "mkdir -p /home/\'{q_user}\'/.ssh && chmod 0700 /home/\'{q_user}\'/.ssh && printf \'%s\\n\' \'{q_key}\' > /home/\'{q_user}\'/.ssh/authorized_keys && chmod 0600 /home/\'{q_user}\'/.ssh/authorized_keys && chown -R \'{q_user}\':\'{q_user}\' /home/\'{q_user}\'/.ssh 2> \'/dev/null\' || true"\n'
        "  - |\n"
        f"    if [ -n '{vm_ip}' ] && [ -n '{gw_ip}' ] && ! ip -4 addr show | grep -q '{vm_ip}/'; then\n"
        '      _if=$(ip -o link show | awk -F\': \' \'$2 != "lo" { sub(/@.*/, "", $2); print $2; exit }\')\n'
        '      if [ -n "${_if}" ]; then\n'
        f"        printf 'auto lo\\niface lo inet loopback\\n\\nauto %s\\niface %s inet static\\n  address %s/24\\n  gateway %s\\n' \"${{_if}}\" \"${{_if}}\" '{vm_ip}' '{gw_ip}' > /etc/network/interfaces\n"
        "        printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf\n"
        "        rc-service networking restart || service networking restart || true\n"
        "      fi\n"
        "    fi\n"
        "  - |\n"
        '    mkdir -p /etc/apt/preferences.d\n'
        '    printf \'Package: systemd*\\nPin: origin ""\\nPin-Priority: -1\\n\' > /etc/apt/preferences.d/no-systemd\n'
        '    apt-get update -qq > "/dev/null" 2>&1 || true\n'
        '    DEBIAN_FRONTEND=noninteractive apt-get install -y openssh-server openrc opendoas sudo || { DEBIAN_FRONTEND=noninteractive apt-get install -y openssh-server openrc doas || true; DEBIAN_FRONTEND=noninteractive apt-get install -y sudo || true; }\n'
        '    if command -v doas > "/dev/null" 2>&1; then\n'
        f"      printf '{doas_rule}\\n' > /etc/doas.conf && chmod 0400 /etc/doas.conf\n"
        "    fi\n"
        '    if command -v sudo > "/dev/null" 2>&1; then\n'
        f"      mkdir -p /etc/sudoers.d && printf '{sudo_rule}\\n' > /etc/sudoers.d/90-vm-{vm_user} && chmod 0440 /etc/sudoers.d/90-vm-{vm_user}\n"
        "    fi\n"
        f'  - "mkdir -p /root/.ssh && chmod 0700 /root/.ssh && printf \'%s\\\\n\' \'{pubkey}\' > /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys"\n'
        '  - "if grep -q \'^Include /etc/ssh/sshd_config.d\' /etc/ssh/sshd_config 2> \'/dev/null\'; then mkdir -p /etc/ssh/sshd_config.d && printf \'PermitRootLogin prohibit-password\\\\n\' > /etc/ssh/sshd_config.d/00-vm-root-login.conf; else sed -i -E \'s/^#?PermitRootLogin.*/PermitRootLogin prohibit-password/\' /etc/ssh/sshd_config; grep -q \'^PermitRootLogin prohibit-password\' /etc/ssh/sshd_config || printf \'PermitRootLogin prohibit-password\\\\n\' >> /etc/ssh/sshd_config; fi"\n'
        '  - "grep -q \'^AcceptEnv HOST_OS\' /etc/ssh/sshd_config || printf \'AcceptEnv HOST_OS LC_RAW_TTY\\\\n\' >> /etc/ssh/sshd_config"\n'
        '  - "rc-update add ssh default > \'/dev/null\' 2>&1 || true"\n'
        '  - "rc-service ssh restart || rc-service ssh start || service ssh restart || /etc/init.d/ssh start || true"\n'
    )


def render_user_data(
    guest_id: str,
    vm_name: str,
    vm_user: str,
    pubkey: str,
    vm_ip: str = "",
    gw_ip: str = "",
    vm_mac: str = "",
    server: bool = False,
    distro: str = "",
) -> str:
    """Render cloud-config user-data for lx, fb, or ix guests."""
    doas_rule, sudo_rule = _elevation_rules(vm_user, server)
    if guest_id == "fb":
        return (
            f"{_CLOUD_HEADER}\n"
            f"hostname: {vm_name}\ntimezone: {_host_timezone()}\n"
            "users:\n"
            f"  - name: {vm_user}\n"
            "    groups: wheel\n"
            "    shell: /bin/sh\n"
            "    ssh_authorized_keys:\n"
            f"      - {pubkey}\n"
            "runcmd:\n"
            '  - "grep -q \'^nameserver \' /etc/resolv.conf 2> \'/dev/null\' || printf \'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n\' > /etc/resolv.conf"\n'
            f'  - "mkdir -p /root/.ssh && chmod 0700 /root/.ssh && echo \'{pubkey}\' >> /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys"\n'
            '  - "sysrc sshd_enable=YES"\n'
            '  - "if [ x$(sysctl -n kern.vm_guest 2>/dev/null) = xhv ]; then sysrc hv_kvp_daemon_enable=YES && service hv_kvp_daemon start || true; fi"\n'
            '  - "grep -q \'^PermitRootLogin\' /etc/ssh/sshd_config || echo \'PermitRootLogin prohibit-password\' >> /etc/ssh/sshd_config"\n'
            '  - "grep -q \'^AcceptEnv HOST_OS\' /etc/ssh/sshd_config || echo \'AcceptEnv HOST_OS LC_RAW_TTY\' >> /etc/ssh/sshd_config"\n'
            '  - "service sshd restart || service sshd start"\n'
            "  - |\n"
            '    (pkg -N > "/dev/null" 2>&1 || env ASSUME_ALWAYS_YES=yes pkg bootstrap -f || true)\n'
            "    env ASSUME_ALWAYS_YES=yes pkg install -y doas || true\n"
            "    env ASSUME_ALWAYS_YES=yes pkg install -y sudo || true\n"
            '    if command -v doas > "/dev/null" 2>&1; then\n'
            f"      mkdir -p /usr/local/etc && printf '{doas_rule}\\n' > /usr/local/etc/doas.conf && chmod 0400 /usr/local/etc/doas.conf\n"
            "    fi\n"
            '    if command -v sudo > "/dev/null" 2>&1; then\n'
            f"      mkdir -p /usr/local/etc/sudoers.d && printf '{sudo_rule}\\n' > /usr/local/etc/sudoers.d/90-vm-{vm_user} && chmod 0440 /usr/local/etc/sudoers.d/90-vm-{vm_user}\n"
            "    fi\n"
        )
    if guest_id == "ix":
        priv_cmd = (
            ""
            if server
            else f'  - "usermod -P \'Primary Administrator\' {vm_user} 2> \'/dev/null\' || true"\n'
        )
        return (
            f"{_CLOUD_HEADER}\n"
            f"hostname: {vm_name}\ntimezone: {_host_timezone()}\n"
            "ssh_authorized_keys:\n"
            f"  - {pubkey}\n"
            "users:\n"
            f"  - name: {vm_user}\n"
            "    shell: /bin/sh\n"
            "    ssh_authorized_keys:\n"
            f"      - {pubkey}\n"
            "runcmd:\n"
            f'  - "if [ -n \'{vm_ip}\' ] && [ -n \'{gw_ip}\' ]; then ipadm delete-if vioif0 2> \'/dev/null\' || true; ipadm create-if vioif0 && ipadm create-addr -T static -a {vm_ip}/24 vioif0/v4; route -p add default {gw_ip} 2> \'/dev/null\' || route add default {gw_ip} || true; fi"\n'
            '  - "grep -q \'^nameserver \' /etc/resolv.conf 2> \'/dev/null\' || printf \'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n\' > /etc/resolv.conf"\n'
            '  - "cp /etc/nsswitch.dns /etc/nsswitch.conf 2> \'/dev/null\' || true"\n'
            f"{priv_cmd}"
            f'  - "mkdir -p /root/.ssh && chmod 0700 /root/.ssh && echo \'{pubkey}\' >> /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys"\n'
            '  - "grep -q \'^PermitRootLogin\' /etc/ssh/sshd_config || echo \'PermitRootLogin prohibit-password\' >> /etc/ssh/sshd_config"\n'
            '  - "grep -q \'^AcceptEnv HOST_OS\' /etc/ssh/sshd_config || echo \'AcceptEnv HOST_OS LC_RAW_TTY\' >> /etc/ssh/sshd_config"\n'
            '  - "printf \'datasource_list: [ NoCloud, None ]\\\\n\' > /etc/cloud/cloud.cfg.d/99_nocloud.cfg && touch /etc/cloud/cloud-init.disabled"\n'
            '  - "if ipadm show-if hv_netvsc0 > \'/dev/null\' 2>&1; then grep -q \'^set dohwcksum = 0\' /etc/system 2> \'/dev/null\' || printf \'set dohwcksum = 0\\n\' >> /etc/system; grep -q \'tx_cksum_offload=0\' /kernel/drv/hv_netvsc.conf 2> \'/dev/null\' || printf \'tx_cksum_offload=0;\\n\' >> /kernel/drv/hv_netvsc.conf; echo \'dohwcksum/W 0\' | mdb -kw > \'/dev/null\' 2>&1 || true; fi"\n'
            '  - "svcadm enable network/ssh || true; svcadm restart network/ssh || true"\n'
        )
    if guest_id == "lx" and distro.strip().lower() == "alpine":
        return _render_alpine_user_data(vm_name, vm_user, pubkey, vm_ip, gw_ip, server)
    if guest_id == "lx" and distro.strip().lower() == "artix":
        return _render_artix_user_data(vm_name, vm_user, pubkey, vm_ip, gw_ip, server)
    if guest_id == "lx" and distro.strip().lower() == "devuan":
        return _render_devuan_user_data(vm_name, vm_user, pubkey, vm_ip, gw_ip, server)
    uid_line = "    uid: '1001'\n" if guest_id == "lx" else "\n"
    sudo_line = (
        "    sudo: ALL=(ALL) ALL\n" if server else "    sudo: ALL=(ALL) NOPASSWD:ALL\n"
    )
    return (
        f"{_CLOUD_HEADER}\n"
        f"hostname: {vm_name}\ntimezone: {_host_timezone()}\n"
        "manage_etc_hosts: true\n"
        "disable_root: false\n"
        "users:\n"
        f"  - name: {vm_user}\n"
        "    shell: /bin/bash\n"
        f"{uid_line}"
        f"{sudo_line}"
        "    ssh_authorized_keys:\n"
        f"      - {pubkey}\n"
        "runcmd:\n"
        f'  - "(getent group sudo > \'/dev/null\' 2>&1 && usermod -aG sudo {vm_user}) || (getent group wheel > \'/dev/null\' 2>&1 && usermod -aG wheel {vm_user}) || true"\n'
        "  - |\n"
        f'    if [ -n \'{vm_ip}\' ] && [ -n \'{gw_ip}\' ] && command -v nmcli > "/dev/null" 2>&1 && ! ip -4 addr show | grep -q \'{vm_ip}/\'; then\n'
        f"      if [ -n '{vm_mac}' ]; then\n"
        f'        nmcli con add type ethernet con-name static-net0 ifname "*" ethernet.mac-address "{vm_mac}" ipv4.method manual ipv4.addresses "{vm_ip}/24" ipv4.gateway "{gw_ip}" ipv4.dns "1.1.1.1,9.9.9.9" connection.autoconnect yes connection.autoconnect-priority 100 && nmcli con up static-net0 || true\n'
        "      else\n"
        '        _if=$(ip -o link show | awk -F\': \' \'$2 != "lo" { sub(/@.*/, "", $2); print $2; exit }\')\n'
        f'        [ -n "${{_if}}" ] && nmcli con add type ethernet ifname "${{_if}}" con-name static-net0 ipv4.method manual ipv4.addresses "{vm_ip}/24" ipv4.gateway "{gw_ip}" ipv4.dns "1.1.1.1,9.9.9.9" connection.autoconnect yes connection.autoconnect-priority 100 && nmcli con up static-net0 || true\n'
        "      fi\n"
        "    fi\n"
        f'  - "mkdir -p /root/.ssh && chmod 0700 /root/.ssh && printf \'%s\\\\n\' \'{pubkey}\' > /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys"\n'
        '  - "if grep -q \'^Include /etc/ssh/sshd_config.d\' /etc/ssh/sshd_config 2> \'/dev/null\'; then mkdir -p /etc/ssh/sshd_config.d && printf \'PermitRootLogin prohibit-password\\\\n\' > /etc/ssh/sshd_config.d/00-vm-root-login.conf; else sed -i -E \'s/^#?PermitRootLogin.*/PermitRootLogin prohibit-password/\' /etc/ssh/sshd_config; grep -q \'^PermitRootLogin prohibit-password\' /etc/ssh/sshd_config || printf \'PermitRootLogin prohibit-password\\\\n\' >> /etc/ssh/sshd_config; fi"\n'
        '  - "grep -q \'^AcceptEnv HOST_OS\' /etc/ssh/sshd_config || printf \'AcceptEnv HOST_OS LC_RAW_TTY\\\\n\' >> /etc/ssh/sshd_config"\n'
        "  - |\n"
        '    if ! command -v doas > "/dev/null" 2>&1; then\n'
        '      if command -v apt-get > "/dev/null" 2>&1; then\n'
        '        apt-get update -qq > "/dev/null" 2>&1 || true\n'
        '        DEBIAN_FRONTEND=noninteractive apt-get install -y opendoas || DEBIAN_FRONTEND=noninteractive apt-get install -y doas || true\n'
        '      elif command -v dnf > "/dev/null" 2>&1; then\n'
        '        dnf install -y opendoas || true\n'
        '      elif command -v pacman > "/dev/null" 2>&1; then\n'
        '        pacman -Sy --noconfirm opendoas || true\n'
        '      elif command -v zypper > "/dev/null" 2>&1; then\n'
        '        zypper --non-interactive install opendoas || true\n'
        '      elif command -v xbps-install > "/dev/null" 2>&1; then\n'
        '        xbps-install -Sy opendoas || true\n'
        '      fi\n'
        '    fi\n'
        '    if command -v doas > "/dev/null" 2>&1; then\n'
        f"      printf '{doas_rule}\\n' > /etc/doas.conf && chmod 0400 /etc/doas.conf\n"
        '    fi\n'
        '    if command -v sudo > "/dev/null" 2>&1; then\n'
        f"      mkdir -p /etc/sudoers.d && printf '{sudo_rule}\\n' > /etc/sudoers.d/90-vm-{vm_user} && chmod 0440 /etc/sudoers.d/90-vm-{vm_user}\n"
        '    fi\n'
        '  - "systemctl restart ssh || systemctl restart sshd || true"\n'
        '  - "if grep -qi microsoft /sys/class/dmi/id/sys_vendor 2>/dev/null; then (command -v apt-get >/dev/null 2>&1 && DEBIAN_FRONTEND=noninteractive apt-get install -y hyperv-daemons >/dev/null 2>&1 && systemctl enable --now hv-kvp-daemon >/dev/null 2>&1) || (command -v dnf >/dev/null 2>&1 && dnf install -y hyperv-daemons >/dev/null 2>&1 && systemctl enable --now hypervkvpd >/dev/null 2>&1) || (command -v pacman >/dev/null 2>&1 && pacman -Sy --noconfirm hyperv >/dev/null 2>&1 && systemctl enable --now hv_kvp_daemon >/dev/null 2>&1) || true; fi"\n'
    )


def render_network_config(
    guest_id: str, vm_ip: str, gw_ip: str, vm_mac: str = ""
) -> str | None:
    """Render netplan/cloud-init v2 network-config when static IP and gateway are set."""
    if not vm_ip or not gw_ip:
        return None
    if guest_id in ("fb", "ix"):
        iface = "vtnet0" if guest_id == "fb" else "vioif0"
        return (
            "version: 2\n"
            "ethernets:\n"
            "  net0:\n"
            "    match:\n"
            f'      name: "{iface}"\n'
            "    addresses:\n"
            f"      - {vm_ip}/24\n"
            f"    gateway4: {gw_ip}\n"
            "    nameservers:\n"
            "      addresses:\n"
            "        - 1.1.1.1\n"
            "        - 9.9.9.9\n"
        )
    match_line = f'macaddress: "{vm_mac}"' if vm_mac else 'name: "e*"'
    return (
        "version: 2\n"
        "ethernets:\n"
        "  net0:\n"
        "    match:\n"
        f"      {match_line}\n"
        "    dhcp4: false\n"
        "    addresses:\n"
        f"      - {vm_ip}/24\n"
        "    routes:\n"
        "      - to: default\n"
        f"        via: {gw_ip}\n"
        "    nameservers:\n"
        "      addresses:\n"
        "        - 1.1.1.1\n"
        "        - 9.9.9.9\n"
    )


def build_cidata_iso(
    guest_id: str,
    vm_name: str,
    vm_user: str,
    vm_ip: str,
    gw_ip: str,
    out_iso: str,
    vm_mac: str = "",
    pubkey: str | None = None,
    server: bool = False,
    distro: str = "",
) -> bool:
    """Generate a NoCloud cidata.iso at out_iso."""
    extra_keys: list[str] = []
    if pubkey is not None:
        key = pubkey
    else:
        all_keys = defaults.find_ssh_pubkeys()
        key = all_keys[0] if all_keys else None
        extra_keys = all_keys[1:]
    if not key:
        ui.err("Nenhuma chave pública SSH (~/.ssh/id_*.pub) encontrada. Gere com 'ssh-keygen -t ed25519' ou defina VM_SSH_PUBKEY.")
        return False
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        (tmp_path / "meta-data").write_text(
            render_meta_data(vm_name), encoding="utf-8", newline="\n"
        )
        ud_text = render_user_data(
            guest_id,
            vm_name,
            vm_user,
            key,
            vm_ip,
            gw_ip,
            vm_mac,
            server=server,
            distro=distro,
        )
        if extra_keys:
            extra_yaml = "".join(f"      - {k}\n" for k in extra_keys)
            marker = f"    ssh_authorized_keys:\n      - {key}\n"
            if marker in ud_text:
                ud_text = ud_text.replace(marker, marker + extra_yaml, 1)
        (tmp_path / "user-data").write_text(
            ud_text,
            encoding="utf-8",
            newline="\n",
        )
        net_cfg = render_network_config(guest_id, vm_ip, gw_ip, vm_mac)
        if net_cfg is not None:
            (tmp_path / "network-config").write_text(
                net_cfg, encoding="utf-8", newline="\n"
            )
        ok = pack_vfat(tmp_path, out_iso, "CIDATA") if str(out_iso).lower().endswith(".img") else pack_iso(tmp_path, out_iso, "cidata")
        if not ok:
            ui.err(
                "Nenhum criador de ISO encontrado "
                "(makefs/xorriso/genisoimage/hdiutil/IMAPI2FS)."
            )
            return False
    return True


def _ps_quote(value: str) -> str:
    return value.replace("'", "''")


def render_autounattend_xml(vm_name: str, vm_user: str) -> str:
    """Render an XML-escaped Windows autounattend.xml with VirtIO drivers."""
    safe_name = xml_escape(vm_name)
    safe_user = xml_escape(vm_user)
    driver_entries = "\n".join(
        f'        <PathAndCredentials wcm:action="add" wcm:keyValue="{idx}">'
        f"<Path>{drive}:\\{drv}\\w11\\amd64</Path></PathAndCredentials>"
        for idx, (drv, drive) in enumerate(
            [
                ("viostor", "D"),
                ("viostor", "E"),
                ("viostor", "F"),
                ("NetKVM", "D"),
                ("NetKVM", "E"),
                ("NetKVM", "F"),
            ],
            1,
        )
    )
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<unattend xmlns="urn:schemas-microsoft-com:unattend">\n'
        '  <settings pass="windowsPE">\n'
        '    <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">\n'
        "      <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>\n"
        "      <InputLocale>en-US</InputLocale>\n"
        "      <SystemLocale>en-US</SystemLocale>\n"
        "      <UILanguage>en-US</UILanguage>\n"
        "      <UserLocale>en-US</UserLocale>\n"
        "    </component>\n"
        '    <component name="Microsoft-Windows-PnpCustomizationsWinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">\n'
        "      <DriverPaths>\n"
        f"{driver_entries}\n"
        "      </DriverPaths>\n"
        "    </component>\n"
        '    <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">\n'
        "      <DiskConfiguration>\n"
        '        <Disk wcm:action="add">\n'
        "          <DiskID>0</DiskID>\n"
        "          <WillWipeDisk>true</WillWipeDisk>\n"
        "          <CreatePartitions>\n"
        '            <CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>260</Size></CreatePartition>\n'
        '            <CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>128</Size></CreatePartition>\n'
        '            <CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>\n'
        "          </CreatePartitions>\n"
        "          <ModifyPartitions>\n"
        '            <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition>\n'
        '            <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>2</PartitionID></ModifyPartition>\n'
        '            <ModifyPartition wcm:action="add"><Order>3</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>\n'
        "          </ModifyPartitions>\n"
        "        </Disk>\n"
        "      </DiskConfiguration>\n"
        "      <ImageInstall>\n"
        "        <OSImage>\n"
        "          <InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo>\n"
        "        </OSImage>\n"
        "      </ImageInstall>\n"
        "      <UserData>\n"
        "        <AcceptEula>true</AcceptEula>\n"
        "      </UserData>\n"
        "    </component>\n"
        "  </settings>\n"
        '  <settings pass="specialize">\n'
        '    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">\n'
        f"      <ComputerName>{safe_name}</ComputerName>\n"
        "      <TimeZone>UTC</TimeZone>\n"
        "    </component>\n"
        "  </settings>\n"
        '  <settings pass="oobeSystem">\n'
        '    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">\n'
        "      <OOBE>\n"
        "        <HideEULAPage>true</HideEULAPage>\n"
        "        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>\n"
        "        <ProtectYourPC>3</ProtectYourPC>\n"
        "        <SkipMachineOOBE>true</SkipMachineOOBE>\n"
        "        <SkipUserOOBE>true</SkipUserOOBE>\n"
        "      </OOBE>\n"
        "      <UserAccounts>\n"
        "        <LocalAccounts>\n"
        '          <LocalAccount wcm:action="add">\n'
        f"            <Name>{safe_user}</Name>\n"
        "            <Group>Administrators</Group>\n"
        "            <Password><Value></Value><PlainText>true</PlainText></Password>\n"
        "          </LocalAccount>\n"
        "        </LocalAccounts>\n"
        "      </UserAccounts>\n"
        "      <AutoLogon>\n"
        "        <Enabled>true</Enabled>\n"
        f"        <Username>{safe_user}</Username>\n"
        "        <Password><Value></Value><PlainText>true</PlainText></Password>\n"
        "        <LogonCount>1</LogonCount>\n"
        "      </AutoLogon>\n"
        "      <FirstLogonCommands>\n"
        '        <SynchronousCommand wcm:action="add">\n'
        "          <Order>1</Order>\n"
        "          <CommandLine>powershell -NoProfile -ExecutionPolicy Bypass -Command \"Get-PSDrive -PSProvider FileSystem | ForEach-Object { $p = Join-Path $_.Root 'setup-ssh.ps1'; if (Test-Path $p) { &amp; $p; break } }\"</CommandLine>\n"
        "        </SynchronousCommand>\n"
        "      </FirstLogonCommands>\n"
        "    </component>\n"
        "  </settings>\n"
        "</unattend>\n"
    )


def render_setup_ssh_ps1(vm_ip: str, vm_gw: str, pubkey: str) -> str:
    """Render the Windows first-logon OpenSSH bootstrap PowerShell script."""
    q_ip = _ps_quote(vm_ip)
    q_gw = _ps_quote(vm_gw)
    q_key = _ps_quote(pubkey)
    return (
        "$ErrorActionPreference = 'SilentlyContinue'\n"
        f"$ip = '{q_ip}'\n"
        f"$gw = '{q_gw}'\n"
        "if ($ip -and $gw) {\n"
        "\t$nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1\n"
        "\tif ($nic) {\n"
        "\t\tNew-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress $ip -PrefixLength 24 -DefaultGateway $gw\n"
        "\t\tSet-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses @('1.1.1.1','9.9.9.9')\n"
        "\t}\n"
        "}\n"
        "Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0\n"
        "Start-Service sshd\n"
        "Set-Service -Name sshd -StartupType Automatic\n"
        "New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22\n"
        "$sshDir = 'C:\\ProgramData\\ssh'\n"
        "New-Item -ItemType Directory -Path $sshDir -Force | Out-Null\n"
        f"Set-Content -Path (Join-Path $sshDir 'administrators_authorized_keys') -Value '{q_key}' -Encoding Ascii\n"
        "icacls (Join-Path $sshDir 'administrators_authorized_keys') /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null\n"
        "$pwsh7 = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe'\n"
        "$defSh = if (Test-Path $pwsh7) { $pwsh7 } else { 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe' }\n"
        "New-ItemProperty -Path 'HKLM:\\SOFTWARE\\OpenSSH' -Name DefaultShell -Value $defSh -PropertyType String -Force | Out-Null\n"
        "Restart-Service sshd\n"
    )


def build_windows_unattend_iso(
    vm_name: str,
    vm_user: str,
    vm_ip: str,
    vm_gw: str,
    out_iso: str,
    pubkey: str | None = None,
) -> bool:
    """Generate a Windows autounattend.iso at out_iso."""
    key = pubkey if pubkey is not None else defaults.find_ssh_pubkey()
    if not key:
        ui.err("Nenhuma chave pública SSH (~/.ssh/id_*.pub) encontrada. Gere com 'ssh-keygen -t ed25519' ou defina VM_SSH_PUBKEY.")
        return False
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        (tmp_path / "autounattend.xml").write_text(
            render_autounattend_xml(vm_name, vm_user), encoding="utf-8", newline="\n"
        )
        (tmp_path / "setup-ssh.ps1").write_text(
            render_setup_ssh_ps1(vm_ip, vm_gw, key), encoding="utf-8", newline="\n"
        )
        if not pack_iso(tmp_path, out_iso, "UNATTEND"):
            ui.err("Nenhum criador de ISO encontrado para gerar autounattend.iso.")
            return False
    return True
