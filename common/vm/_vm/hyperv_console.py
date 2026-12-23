# ----------------------------------------------------------------
# Module: Hyper-V Gen 1 Keyboard (WMI) & OpenBSD Autoinstall Bridge
# ----------------------------------------------------------------
"""Helpers to drive Hyper-V Gen 1 boot consoles and OpenBSD autoinstall(8)."""

from __future__ import annotations

import functools
import http.server
import re
import shutil
import subprocess
import tempfile
import threading
import time
from pathlib import Path

from . import cidata, defaults, ui


def _ps_exe() -> str:
    return (
        shutil.which("pwsh.exe")
        or shutil.which("pwsh")
        or shutil.which("powershell.exe")
        or shutil.which("powershell")
        or "pwsh"
    )


def send_vm_keys(vm_name: str, lines: list[str], delay_ms: int = 400) -> bool:
    """Inject text lines (and Enter keys) into a Hyper-V VM via WMI Msvm_Keyboard."""
    safe_vm = vm_name.replace("'", "''")
    steps = []
    for item in lines:
        if item == "<ENTER>":
            steps.append("$null = Invoke-CimMethod -InputObject $kb -MethodName TypeKey -Arguments @{ keyCode = 13 }")
        else:
            esc = item.replace("'", "''")
            steps.append(f"$null = Invoke-CimMethod -InputObject $kb -MethodName TypeText -Arguments @{{ asciiText = '{esc}' }}")
            steps.append("$null = Invoke-CimMethod -InputObject $kb -MethodName TypeKey -Arguments @{ keyCode = 13 }")
        steps.append(f"Start-Sleep -Milliseconds {int(delay_ms)}")
    script = (
        "$ErrorActionPreference = 'Stop'\n"
        f"$cs = Get-CimInstance -Namespace root\\virtualization\\v2 -ClassName Msvm_ComputerSystem -Filter \"ElementName='{safe_vm}'\"\n"
        "if (-not $cs) { throw 'VM nao encontrada no WMI' }\n"
        "$kb = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_Keyboard | Select-Object -First 1\n"
        "if (-not $kb) { throw 'Msvm_Keyboard indisponivel' }\n"
        + "\n".join(steps)
    )
    proc = subprocess.run(
        [_ps_exe(), "-NoProfile", "-NonInteractive", "-Command", script],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        check=False,
    )
    if proc.returncode != 0 and proc.stderr:
        ui.warn(f"Msvm_Keyboard falhou em '{vm_name}': {proc.stderr.strip().splitlines()[-1]}")
    return proc.returncode == 0


def default_switch_host_ip() -> str:
    """Return the IPv4 address of the host vEthernet (Default Switch) adapter."""
    script = (
        "$ip = Get-NetIPAddress -InterfaceAlias '*Default Switch*' -AddressFamily IPv4 "
        "-ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty IPAddress; "
        "if ($ip) { $ip }"
    )
    proc = subprocess.run(
        [_ps_exe(), "-NoProfile", "-NonInteractive", "-Command", script],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    for line in proc.stdout.replace("\r", "").splitlines():
        cand = line.strip()
        if re.match(r"^\d+\.\d+\.\d+\.\d+$", cand):
            return cand
    return ""


def render_openbsd_install_conf(vm_name: str, vm_user: str, pubkey: str) -> str:
    """Render an official OpenBSD autoinstall(8) response file for Hyper-V Gen 1."""
    tz = cidata._host_timezone()
    return "\n".join(
        [
            "Change the default console to com0 = yes",
            "Which speed should com0 use = 115200",
            f"System hostname = {vm_name}",
            "Which network interface do you wish to configure = hvn0",
            "IPv4 address for hvn0 = autoconf",
            "IPv6 address for hvn0 = none",
            "Which network interface do you wish to configure = done",
            "Password for root account = *************",
            f"Public ssh key for root account = {pubkey}",
            "Start sshd(8) by default = yes",
            "Do you expect to run the X Window System = no",
            f"Setup a user = {vm_user}",
            f"Full name for user {vm_user} = {vm_user}",
            f"Password for user {vm_user} = *************",
            f"Public ssh key for user {vm_user} = {pubkey}",
            "Allow root ssh login = prohibit-password",
            f"What timezone are you in = {tz or 'UTC'}",
            "Which disk is the root disk = wd0",
            "Encrypt the root disk with a = no",
            "Use (W)hole disk MBR, whole disk (G)PT = gpt",
            "Use (A)uto layout = a",
            "Which disk do you wish to initialize = done",
            "Location of sets = http",
            "HTTP proxy URL = none",
            "HTTP Server = cdn.openbsd.org",
            "Set name(s) = -x* -game*",
            "Set name(s) = done",
            "Directory does not contain SHA256.sig. Continue without verification = no",
            "",
        ]
    )


class _QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        return


def serve_install_conf(content: str, bind_ip: str = "0.0.0.0") -> tuple[http.server.ThreadingHTTPServer, int, tempfile.TemporaryDirectory[str]]:
    """Serve install.conf on an ephemeral HTTP port in a background thread."""
    tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
    (Path(tmp.name) / "install.conf").write_text(content, encoding="utf-8", newline="\n")
    handler = functools.partial(_QuietHandler, directory=tmp.name)
    httpd = http.server.ThreadingHTTPServer((bind_ip, 0), handler)
    port = httpd.server_address[1]
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    return httpd, port, tmp


def _wait_tcp_port(ip: str, port: int = 22, timeout: float = 2.0) -> bool:
    import socket

    try:
        with socket.create_connection((ip, port), timeout=timeout):
            return True
    except OSError:
        return False


def _resolve_vm_ip(vm_name: str, win_ps: str) -> str:
    proc = subprocess.run(
        [_ps_exe(), "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", win_ps, "ip", vm_name],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    for line in proc.stdout.replace("\r", "").splitlines():
        cand = line.strip()
        if re.match(r"^\d+\.\d+\.\d+\.\d+$", cand) and not cand.startswith(("169.254.", "127.", "0.")):
            return cand
    return ""


def provision_netbsd_hyperv(
    vm_name: str, vm_user: str, pubkey: str, win_ps: str, timeout_sec: int = 180
) -> tuple[bool, str]:
    """Provision NetBSD on Hyper-V Gen 1 via WMI Msvm_Keyboard once sshd is listening."""
    deadline = time.monotonic() + timeout_sec
    vm_ip = ""
    while time.monotonic() < deadline:
        vm_ip = _resolve_vm_ip(vm_name, win_ps)
        if vm_ip and _wait_tcp_port(vm_ip, 22, 1.5):
            break
        time.sleep(2.0)
    if not vm_ip or not _wait_tcp_port(vm_ip, 22, 1.5):
        ui.err(f"NetBSD '{vm_name}' não subiu DHCP/sshd dentro do tempo limite.")
        return False, ""
    time.sleep(1.5)
    cmds = [
        "root",
        f"hostname {vm_name}",
        "mkdir -p /root/.ssh && chmod 700 /root/.ssh",
        f"printf '%s\\n' '{pubkey}' > /root/.ssh/authorized_keys",
        "chmod 600 /root/.ssh/authorized_keys",
        "printf 'PermitRootLogin prohibit-password\\nAcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config",
        f"id {vm_user} >/dev/null 2>&1 || useradd -m -G wheel -s /bin/sh {vm_user}",
        f"mkdir -p /home/{vm_user}/.ssh && cp /root/.ssh/authorized_keys /home/{vm_user}/.ssh/authorized_keys",
        f"chown -R {vm_user}:wheel /home/{vm_user}/.ssh && chmod 700 /home/{vm_user}/.ssh && chmod 600 /home/{vm_user}/.ssh/authorized_keys",
        f"printf 'hostname=\"{vm_name}\"\\nsshd=YES\\ndhcpcd=YES\\n' >> /etc/rc.conf",
        "/etc/rc.d/sshd restart",
    ]
    if not send_vm_keys(vm_name, cmds, delay_ms=450):
        return False, vm_ip
    ssh_exe = shutil.which("ssh.exe") or shutil.which("ssh") or "ssh"
    for _ in range(15):
        proc = subprocess.run(
            [
                ssh_exe,
                "-n",
                "-o",
                "BatchMode=yes",
                "-o",
                "ConnectTimeout=4",
                "-o",
                "StrictHostKeyChecking=accept-new",
                f"root@{vm_ip}",
                "true",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        if proc.returncode == 0:
            return True, vm_ip
        time.sleep(1.5)
    ui.err(f"SSH sem senha não respondeu em root@{vm_ip} após provisionar NetBSD.")
    return False, vm_ip


def run_netbsd_com1_boot(vm_name: str, delay_sec: float = 0.5) -> None:
    """Wait briefly after Gen 1 power-on and redirect NetBSD boot menu to COM1."""
    time.sleep(delay_sec)
    send_vm_keys(vm_name, ["3", "consdev com0,115200", "boot"], delay_ms=400)


def _write_slow(con: object, data: bytes, delay: float = 0.05) -> None:
    """Send bytes one at a time so polling bootloaders (CDBOOT) do not drop characters."""
    import ctypes

    for ch in data:
        if getattr(con, "win_pipe", False):
            nw = ctypes.c_uint32(0)
            buf = ctypes.create_string_buffer(bytes([ch]), 1)
            con._k32.WriteFile(con.fd, buf, 1, ctypes.byref(nw), None)
        else:
            con.write_frame(bytes([ch]))
        time.sleep(delay)


def run_openbsd_hyperv_autoinstall(
    vm_name: str, vm_user: str, pubkey: str, timeout_sec: int = 480
) -> bool:
    """Drive official OpenBSD autoinstall(8) on Hyper-V Gen 1 via COM1 + local HTTP."""
    host_ip = default_switch_host_ip()
    if not host_ip:
        ui.err("Não foi possível obter IP do host em 'vEthernet (Default Switch)'.")
        return False
    conf = render_openbsd_install_conf(vm_name, vm_user, pubkey)
    httpd, port, tmp = serve_install_conf(conf, "0.0.0.0")
    url = f"http://{host_ip}:{port}/install.conf"
    ui.step(f"OpenBSD autoinstall(8) ativo em {url}; redirecionando boot para COM1...")
    try:
        import importlib.util

        prov_path = defaults.vm_dir() / "netbsd-provision.py"
        spec = importlib.util.spec_from_file_location("_nb_serial", prov_path)
        if spec is None or spec.loader is None:
            return False
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        deadline = time.monotonic() + timeout_sec
        pipe_path = f"\\\\.\\pipe\\{vm_name}-com1"
        with mod.SerialConsole(pipe_path, deadline) as con:
            time.sleep(1.5)
            send_vm_keys(vm_name, ["stty com0 115200", "set tty com0"], delay_ms=400)
            con.expect([b"boot>"], poke_interval=5.0, poke_bytes=b"")
            _write_slow(con, b"boot\r")
            host_prompt = f"{vm_name}#".encode("ascii")
            pat = con.expect([b"(A)utoinstall", b"Autoinstall", b"Response file location", host_prompt, b"# "], poke_interval=20.0, poke_bytes=b"")
            if pat in (host_prompt, b"# "):
                ui.err("OpenBSD autoinstall(8) caiu para shell inesperadamente.")
                return False
            if pat in (b"(A)utoinstall", b"Autoinstall"):
                _write_slow(con, b"a\r")
                con.expect([b"Response file location", b"Location of response file", b"Network interface"], poke_interval=10.0)
            _write_slow(con, url.encode("ascii") + b"\r", delay=0.02)
            con.expect([b"CONGRATULATIONS", b"login:"], poke_interval=30.0, poke_bytes=b"")
        safe_vm = vm_name.replace("'", "''")
        subprocess.run(
            [_ps_exe(), "-NoProfile", "-NonInteractive", "-Command", f"Set-VMDvdDrive -VMName '{safe_vm}' -Path $null -ErrorAction SilentlyContinue"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False,
        )
        return True
    except TimeoutError as exc:
        ui.err(f"OpenBSD autoinstall(8) via COM1 expirou: {exc}")
        return False
    finally:
        httpd.shutdown()
        httpd.server_close()
        tmp.cleanup()
