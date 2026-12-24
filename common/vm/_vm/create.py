# ----------------------------------------------------------------
# Module: Unified Zero-Touch VM Provisioning Orchestrator
# ----------------------------------------------------------------
"""CLI parser, guards, image lifecycle, and backend dispatch for vm-create."""

from __future__ import annotations

__lazy_modules__ = ["shutil", "subprocess", "tempfile"]

import os
import shutil
import subprocess
import tempfile
from dataclasses import dataclass, field
import sys
from pathlib import Path

from . import _isa, cidata, defaults, images, state, ui
from .profile import ProvisionProfile

_SHORT_USAGE = (
    "Uso: vm-create.sh <lx|fb|ob|nb|ix|wn|mx|ad> [--name N] "
    "[--shell|--no-shell] [--setup[=R]|--no-setup] [--profile|--no-profile] "
    "[--editors[=L]|--no-editors] [--vault] [--none] [--distro D] [--dry-run]"
)

_HELP_TEXT = "\n".join(
    [
        "Uso: vm-create.sh <lx|fb|ob|nb|ix|wn|mx|ad> [opções]",
        "  --name NOME          Nome da VM",
        "  --ram 2G             Memória RAM alocada",
        "  --cpus 2             Número de vCPUs",
        "  --disk 20G           Tamanho do disco",
        "  --ip IP              IP estático (Bhyve)",
        "  --version VER        Versão específica da imagem (padrão: mais recente)",
        "  --fs ufs|zfs         Filesystem da imagem FreeBSD (padrão: ufs)",
        "  --distro D           Distro Linux para lx: debian (padrão), rocky ou alpine",
        "  --iso CAMINHO        ISO local opcional para guest wn (Windows)",
        "  --no-verify          Ignora verificação de checksum (não recomendado)",
        "  --shell / --no-shell         Habilita/desabilita Shell (padrão: sim)",
        "  --setup[=R] / --no-setup     Clona Setup e opcionalmente roda receita (dev|server|icpc|contest)",
        "  --profile / --no-profile     Habilita/desabilita Profile (padrão: sim)",
        "  --editors[=L] / --no-editors Instala editores (all|emacs,helix,neovim,vim; padrão: não)",
        "  --vault / --no-vault         Clona Vault privado via ssh -A (padrão: não)",
        "  --none / --vanilla           Desabilita todas as camadas extras",
        "  --with CAMADAS               Composição livre: shell,setup[:R],profile,editors[:L],vault,share,all,none",
        "  --share [DIR]                Espelha $HOME (ou DIR) RW (--share-ro para RO, --no-share desliga)",
        "  --gui, -g | --cli            Modo gráfico (VNC/SPICE) ou serial headless (padrão: --cli)",
        "  --engine E                   Engine Android (waydroid|emulator|x86)",
        "  --keep-image                 Preserva imagem base em cache após criação",
        "  -n, --dry-run        Valida URL de imagem e parâmetros sem criar VM",
    ]
)


@dataclass
class CreateOptions:
    """Parsed arguments for a single vm-create invocation."""

    guest_id: str
    vm_name: str
    vm_user: str
    vm_ip: str = ""
    vm_name_explicit: bool = False
    vm_user_explicit: bool = False
    vm_ip_explicit: bool = False
    ram: str = "2G"
    cpus: str = "2"
    disk: str = "20G"
    ram_explicit: bool = False
    disk_explicit: bool = False
    keep_image: bool = False
    dry_run: bool = False
    version: str = ""
    fs: str = "ufs"
    distro: str = ""
    iso_path: str = ""
    no_verify: bool = False
    gui: bool = False
    engine: str = ""
    show_help: bool = False
    profile: ProvisionProfile = field(default_factory=ProvisionProfile)


def parse_args(argv: list[str]) -> CreateOptions | None:
    """Parse vm-create CLI arguments; return None on error."""
    if not argv:
        ui.err(_SHORT_USAGE)
        return None
    if argv[0] in ("-h", "--help"):
        return CreateOptions(guest_id="", vm_name="", vm_user="", show_help=True)
    guest_id = argv[0]
    if guest_id not in defaults.VALID_GUESTS:
        if not defaults.require_bare_metal(f"vm-create ({guest_id})"):
            return None
        ui.err(
            f"Guest inválido '{guest_id}'. Use lx, fb, ob, nb, ix, wn, mx ou ad."
        )
        return None
    opts = CreateOptions(
        guest_id=guest_id,
        vm_name=defaults.default_name(guest_id),
        vm_user=defaults.default_user(guest_id),
        ram=os.environ.get("VM_RAM", "") or "2G",
        cpus=os.environ.get("VM_CPUS", "") or "2",
        disk=os.environ.get("VM_DISK", "") or "20G",
        gui=os.environ.get("VM_GUI", "0") == "1",
    )
    value_flags = {
        "--name",
        "--ram",
        "--cpus",
        "--disk",
        "--user",
        "--ip",
        "--version",
        "--fs",
        "--distro",
        "--iso",
        "--engine",
    }
    idx = 1
    while idx < len(argv):
        arg = argv[idx]
        if arg in ("-h", "--help"):
            opts.show_help = True
            return opts
        key = arg.split("=", 1)[0] if "=" in arg else arg
        if key in value_flags:
            if "=" in arg:
                val = arg.split("=", 1)[1]
                idx += 1
            elif idx + 1 < len(argv):
                val = argv[idx + 1]
                idx += 2
            else:
                ui.err(f"Opção {key} requer valor.")
                return None
            _assign_value(opts, key, val)
        elif arg in ("--gui", "-g"):
            opts.gui = True
            idx += 1
        elif arg == "--cli":
            opts.gui = False
            idx += 1
        elif arg == "--no-verify":
            opts.no_verify = True
            idx += 1
        elif arg == "--keep-image":
            opts.keep_image = True
            idx += 1
        elif arg in ("-n", "--dry-run"):
            opts.dry_run = True
            idx += 1
        else:
            try:
                matched, consumed = opts.profile.consume_flag(argv[idx:])
            except ValueError:
                return None
            if not matched:
                ui.err(f"Opção desconhecida: {arg}")
                return None
            idx += consumed
    if opts.guest_id == "lx" and opts.distro:
        if opts.distro not in ("debian", "rocky", "alpine"):
            ui.err(
                f"Distro inválida: '{opts.distro}' "
                "(use debian, rocky ou alpine)."
            )
            return None
        if opts.distro in ("rocky", "alpine"):
            if not opts.vm_name_explicit:
                opts.vm_name = defaults.default_name("lx", opts.distro)
            if not opts.vm_user_explicit:
                opts.vm_user = defaults.default_user("lx", opts.distro)
    return opts


def _assign_value(opts: CreateOptions, key: str, val: str) -> None:
    if key == "--name":
        opts.vm_name = val
        opts.vm_name_explicit = True
    elif key == "--ram":
        opts.ram = val
        opts.ram_explicit = True
    elif key == "--cpus":
        opts.cpus = val
    elif key == "--disk":
        opts.disk = val
        opts.disk_explicit = True
    elif key == "--user":
        opts.vm_user = val
        opts.vm_user_explicit = True
    elif key == "--ip":
        opts.vm_ip = val
        opts.vm_ip_explicit = True
    elif key == "--version":
        opts.version = val
    elif key == "--fs":
        opts.fs = val
    elif key == "--distro":
        opts.distro = val.strip().lower()
    elif key == "--iso":
        opts.iso_path = val
    elif key == "--engine":
        opts.engine = val


def _cleanup_image_cache(img_path: str, keep_image: bool) -> None:
    if keep_image or not img_path:
        return
    if img_path.endswith("-bsd.rd"):
        return
    path = Path(img_path)
    if path.is_file():
        path.unlink(missing_ok=True)
    xdg_cache = os.environ.get("XDG_CACHE_HOME", "") or str(Path.home() / ".cache")
    cache_dir = Path(xdg_cache) / "vm-images"
    try:
        if cache_dir.is_dir():
            cache_dir.rmdir()
    except OSError:
        pass


def _cygpath_w(path: str) -> str:
    if not path or shutil.which("cygpath") is None:
        return path
    proc = subprocess.run(
        ["cygpath", "-w", path],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    return proc.stdout.strip() if proc.returncode == 0 and proc.stdout.strip() else path


def _kvm_resolve_ip(setup_root: Path, vm_name: str) -> str:
    script = (
        '_setup_root="$1"; . "${_setup_root}/core/ui.sh"; '
        '. "${_setup_root}/common/vm/common.sh"; _vm_kvm_resolve_ip "$2" 15 || true'
    )
    proc = subprocess.run(
        ["sh", "-c", script, "sh", str(setup_root), vm_name],
        stdout=subprocess.PIPE,
        text=True,
        check=False,
    )
    return proc.stdout.strip()


def _run_checked(argv: list[str], env: dict[str, str]) -> int:
    return subprocess.run(argv, env=env, check=False).returncode


def _dispatch_windows(
    opts: CreateOptions, img_path: str, vm_dir: Path, env: dict[str, str]
) -> tuple[int, str]:
    ssh_key = ""
    if opts.guest_id in ("nb", "ob"):
        ssh_key = defaults.find_ssh_pubkey() or ""
        if not ssh_key:
            label = "NetBSD" if opts.guest_id == "nb" else "OpenBSD"
            ui.err(f"Nenhuma chave pública SSH encontrada para provisionar {label}.")
            return 1, ""
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        ci_iso = ""
        if opts.guest_id == "wn":
            ci_iso = os.path.join(tmp, "autounattend.iso")
            if not cidata.build_windows_unattend_iso(
                opts.vm_name, opts.vm_user, "", "", ci_iso
            ):
                return 1, ""
        elif opts.guest_id in ("lx", "fb", "ix"):
            use_img = opts.guest_id != "ix" and shutil.which("qemu-img") is not None
            ci_iso = os.path.join(tmp, "cidata.img" if use_img else "cidata.iso")
            if not cidata.build_cidata_iso(
                opts.guest_id,
                opts.vm_name,
                opts.vm_user,
                "",
                "",
                ci_iso,
                server=opts.profile.is_server(),
                distro=opts.distro or ("debian" if opts.guest_id == "lx" else ""),
            ):
                return 1, ""
        win_ci = _cygpath_w(ci_iso) if ci_iso else ""
        win_img = _cygpath_w(img_path)
        ps_exe = (
            shutil.which("pwsh.exe")
            or shutil.which("pwsh")
            or shutil.which("powershell.exe")
            or shutil.which("powershell")
            or "pwsh"
        )
        win_ps = _cygpath_w(str(vm_dir / "backend-hyperv.ps1"))
        rc = _run_checked(
            [
                ps_exe,
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "Bypass",
                "-File",
                win_ps,
                "create",
                opts.vm_name,
                "-GuestId",
                opts.guest_id,
                "-ImagePath",
                win_img,
                "-IsoPath",
                win_ci,
                "-Memory",
                opts.ram,
                "-Cpus",
                opts.cpus,
                "-DiskSize",
                opts.disk,
            ],
            env,
        )
        if rc != 0:
            return rc, ""

        def _rollback_vm() -> None:
            subprocess.run(
                [ps_exe, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", win_ps, "destroy", opts.vm_name],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                env=env,
                check=False,
            )

        if opts.guest_id == "nb":
            from . import hyperv_console

            ui.step(f"Provisionando NetBSD '{opts.vm_name}' via Msvm_Keyboard (Hyper-V Gen 1)...")
            ok_nb, nb_ip = hyperv_console.provision_netbsd_hyperv(
                opts.vm_name, opts.vm_user, ssh_key, win_ps
            )
            if not ok_nb:
                _rollback_vm()
                return 1, ""
            return 0, nb_ip
        elif opts.guest_id == "ob":
            from . import hyperv_openbsd

            if not hyperv_openbsd.run_openbsd_hyperv_autoinstall(
                opts.vm_name, opts.vm_user, ssh_key
            ):
                _rollback_vm()
                return 1, ""
        import re as _re
        import time as _time

        resolved_ip = ""
        for _attempt in range(15):
            proc = subprocess.run(
                [ps_exe, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", win_ps, "ip", opts.vm_name],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
                env=env,
                check=False,
            )
            for _line in proc.stdout.replace("\r", "").splitlines():
                _cand = _line.strip()
                if _re.match(r"^\d+\.\d+\.\d+\.\d+$", _cand) and not _cand.startswith(("169.254.", "127.", "0.")):
                    resolved_ip = _cand
                    break
            if resolved_ip:
                break
            _time.sleep(3)
        return 0, resolved_ip


def _apply_size_defaults(opts: CreateOptions) -> None:
    if opts.guest_id == "mx":
        if not opts.ram_explicit and not os.environ.get("VM_RAM"):
            opts.ram = "4G"
        try:
            if int(opts.cpus) < 4:
                opts.cpus = "4"
        except ValueError:
            pass
        if not opts.disk_explicit and not os.environ.get("VM_DISK"):
            opts.disk = "40G"
    elif opts.guest_id == "wn":
        if not opts.ram_explicit and not os.environ.get("VM_RAM"):
            opts.ram = "4G"
        if not opts.disk_explicit and not os.environ.get("VM_DISK"):
            opts.disk = "40G"


def _dispatch_backend(
    opts: CreateOptions,
    current_os: str,
    img_path: str,
    setup_root: Path,
    vm_dir: Path,
    env: dict[str, str],
) -> tuple[int, str, str]:
    vm_ip = opts.vm_ip
    ssh_port = "22"
    if current_os == "freebsd":
        rc = _run_checked(
            ["sh", str(vm_dir / "backend-bhyve.sh"), "create", opts.vm_name, opts.guest_id, img_path, opts.vm_user, vm_ip, opts.ram, opts.cpus, opts.disk],
            env,
        )
        return rc, vm_ip, ssh_port
    if current_os == "illumos":
        rc = _run_checked(
            ["sh", str(vm_dir / "backend-illumos-bhyve.sh"), "create", opts.vm_name, opts.guest_id, img_path, opts.vm_user, vm_ip, opts.ram, opts.cpus, opts.disk],
            env,
        )
        return rc, vm_ip, ssh_port
    if current_os == "linux":
        rc = _run_checked(
            ["sh", str(vm_dir / "backend-kvm.sh"), "create", opts.vm_name, opts.guest_id, img_path, opts.vm_user, vm_ip, opts.ram, opts.cpus, opts.disk],
            env,
        )
        if rc != 0:
            return rc, vm_ip, ssh_port
        resolved = "" if opts.guest_id == "wn" else _kvm_resolve_ip(setup_root, opts.vm_name)
        return 0, resolved, ssh_port
    if current_os in ("macos", "netbsd"):
        if opts.guest_id == "mx" and current_os == "macos":
            script = str(vm_dir / "backend-macos-vz.sh")
            rc = _run_checked(
                ["sh", script, "create", opts.vm_name, opts.vm_user, opts.ram, opts.cpus, opts.disk],
                env,
            )
            if rc != 0:
                return rc, vm_ip, ssh_port
            proc = subprocess.run(
                ["sh", script, "ip", opts.vm_name],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
                env=env,
                check=False,
            )
            return 0, proc.stdout.strip(), ssh_port
        script = str(vm_dir / "backend-qemu.sh")
        rc = _run_checked(
            ["sh", script, "create", opts.vm_name, opts.guest_id, img_path, opts.vm_user, "127.0.0.1", opts.ram, opts.cpus, opts.disk],
            env,
        )
        if rc != 0:
            return rc, vm_ip, ssh_port
        proc = subprocess.run(
            ["sh", script, "port", opts.vm_name, opts.guest_id],
            stdout=subprocess.PIPE,
            text=True,
            env=env,
            check=False,
        )
        return 0, "127.0.0.1", proc.stdout.strip() or "22"
    if current_os == "openbsd":
        rc = _run_checked(
            ["sh", str(vm_dir / "backend-vmm.sh"), "create", opts.vm_name, opts.guest_id, img_path, opts.vm_user, vm_ip, opts.ram, opts.cpus, opts.disk],
            env,
        )
        return rc, vm_ip, ssh_port
    if current_os == "windows":
        rc, resolved = _dispatch_windows(opts, img_path, vm_dir, env)
        return rc, resolved, ssh_port
    ui.err(f"Criação automática de VM não suportada em '{current_os}'.")
    return 1, vm_ip, ssh_port


def _render_help_text() -> str:
    """Render --help with host ISA incompatibilities highlighted in red."""
    host = _isa.detect_host_isa()
    use_color = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
    lines = [_HELP_TEXT]
    notes: list[str] = []
    for target, label in (
        ("rocky", "lx --distro rocky"),
        ("debian", "lx --distro debian"),
        ("alpine", "lx --distro alpine"),
        ("freebsd", "fb (FreeBSD)"),
        ("openbsd", "ob (OpenBSD)"),
        ("netbsd", "nb (NetBSD)"),
        ("omnios", "ix (OmniOS)"),
        ("windows", "wn (Windows)"),
    ):
        ok, reason = _isa.check_compat(target, host)
        if not ok:
            msg = f"  [INCOMPATÍVEL] {label}: {reason}"
            notes.append(f"\x1b[31m{msg}\x1b[0m" if use_color else msg)
    if notes:
        lines.append(f"\nCompatibilidade ISA deste host ({host.arch}, {host.tier}):")
        lines.extend(notes)
    return "\n".join(lines)


def run_cli(argv: list[str], client: images.HttpClient | None = None) -> int:
    """Execute the vm-create.sh workflow."""
    opts = parse_args(argv)
    if opts is None:
        return 1
    if opts.show_help:
        print(_render_help_text())
        return 0
    if not defaults.require_bare_metal(f"vm-create ({opts.guest_id})"):
        return 1
    current_os = defaults.host_os()
    if opts.gui and current_os == "openbsd":
        ui.err(
            "OpenBSD vmm(4)/vmd(8) não suporta framebuffer gráfico (--gui); "
            "use modo --cli (serial)."
        )
        return 1
    root = defaults.setup_root()
    vdir = defaults.vm_dir()
    vm_distro = (
        (opts.distro or "debian").lower()
        if opts.guest_id == "lx"
        else opts.distro.lower()
    )
    env = os.environ.copy()
    env["VM_GUI"] = "1" if opts.gui else "0"
    env["VM_DISTRO"] = vm_distro
    if opts.guest_id == "ad":
        ad_argv = [
            "sh",
            str(vdir / "backend-android.sh"),
            "create",
            opts.vm_name,
            "--ram",
            opts.ram,
            "--cpus",
            opts.cpus,
            "--disk",
            opts.disk,
        ]
        if opts.engine:
            ad_argv.extend(["--engine", opts.engine])
        if opts.iso_path:
            ad_argv.extend(["--iso", opts.iso_path])
        ad_argv.append("--gui" if opts.gui else "--cli")
        if opts.dry_run:
            ad_argv.append("--dry-run")
        return _run_checked(ad_argv, env)
    if not opts.vm_ip_explicit or not opts.vm_ip:
        opts.vm_ip = state.alloc_ip(opts.guest_id, opts.vm_name)
    if current_os in ("freebsd", "illumos"):
        img_fmt = "raw"
    elif (
        current_os == "windows"
        and opts.guest_id == "lx"
        and opts.distro == "alpine"
        and shutil.which("qemu-img") is None
    ):
        img_fmt = "vhd"
    else:
        img_fmt = "qcow2"
    if opts.guest_id == "mx" and current_os != "macos":
        ui.err(
            "Guest 'mx' (macOS VM) é exclusivo de hosts macOS "
            f"(Virtualization.framework / IPSW automático; SO atual: '{current_os}')."
        )
        return 1
    _apply_size_defaults(opts)
    if opts.dry_run:
        if opts.guest_id == "mx":
            ui.ok(
                f"Dry-run vm-create (mx -> {opts.vm_name}, {opts.ram}, "
                f"{opts.cpus} vCPU, {opts.disk}, host={current_os}, "
                f"ipsw=auto, perfil={opts.profile.summary()})."
            )
            return 0
        if opts.guest_id == "wn":
            if images.resolve_windows_iso(opts.iso_path, True, client) is None:
                return 1
            if images.resolve_virtio_win_iso(True, client) is None:
                return 1
            iso_label = opts.iso_path or "auto"
            ui.ok(
                f"Dry-run vm-create (wn -> {opts.vm_name}, {opts.ram}, "
                f"{opts.cpus} vCPU, {opts.disk}, host={current_os}, "
                f"iso={iso_label}, perfil={opts.profile.summary()})."
            )
            return 0
        res = images.ensure_image(
            guest=opts.guest_id,
            fmt=img_fmt,
            version=opts.version,
            fs=opts.fs,
            distro=opts.distro or "debian",
            verify=not opts.no_verify,
            dry_run=True,
            client=client,
        )
        if res is None:
            return 1
        fs_part = f"fs={opts.fs}, " if opts.guest_id == "fb" else ""
        ui.ok(
            f"Dry-run vm-create ({opts.guest_id} -> {opts.vm_name}, {opts.ram}, "
            f"{opts.cpus} vCPU, {opts.disk}, {fs_part}host={current_os}, "
            f"perfil={opts.profile.summary()})."
        )
        return 0
    opts.profile.prompt_interactive(opts.vm_name)
    is_srv = opts.profile.is_server()
    env["VM_SERVER"] = "1" if is_srv else "0"
    env["VM_NOPASS"] = "0" if is_srv else "1"
    if opts.profile.share_dir:
        env["VM_SHARE_DIR"] = opts.profile.share_dir
    img_path = ""
    if opts.guest_id == "mx":
        img_path = "ipsw:auto"
    elif opts.guest_id == "wn":
        win_iso = images.resolve_windows_iso(opts.iso_path, False, client)
        virtio_iso = images.resolve_virtio_win_iso(False, client) if win_iso else None
        if not win_iso or not virtio_iso:
            return 1
        img_path = win_iso
        env["VM_VIRTIO_ISO"] = virtio_iso
    else:
        resolved_img = images.ensure_image(
            guest=opts.guest_id,
            fmt=img_fmt,
            version=opts.version,
            fs=opts.fs,
            distro=opts.distro or "debian",
            verify=not opts.no_verify,
            dry_run=False,
            client=client,
        )
        if not resolved_img:
            return 1
        img_path = resolved_img
    try:
        rc, vm_ip, ssh_port = _dispatch_backend(opts, current_os, img_path, root, vdir, env)
        if rc != 0:
            return rc
        state.state_save(
            opts.vm_name,
            opts.guest_id,
            opts.vm_user,
            vm_ip,
            ssh_port,
            current_os,
            vm_distro,
        )
        if not opts.profile.is_empty() and vm_ip:
            boot_rc = _run_checked(
                [
                    "sh",
                    str(vdir / "bootstrap.sh"),
                    opts.guest_id,
                    opts.vm_user,
                    vm_ip,
                    "--port",
                    ssh_port,
                    *opts.profile.to_boot_argv(),
                ],
                env,
            )
            if boot_rc != 0:
                return boot_rc
        elif opts.profile.is_empty():
            if vm_ip and opts.guest_id in ("lx", "fb", "ob", "nb"):
                elev_rc = _run_checked(
                    [
                        "sh",
                        str(vdir / "bootstrap.sh"),
                        opts.guest_id,
                        opts.vm_user,
                        vm_ip,
                        "--port",
                        ssh_port,
                        "--none",
                        "--elevation-only",
                    ],
                    env,
                )
                if elev_rc != 0:
                    ui.warn(
                        f"Não foi possível concluir a elevação automática (sudo/doas) em '{opts.vm_name}'; "
                        f"execute '{opts.guest_id} bootstrap' ou configure via '{opts.guest_id} --root'."
                    )
            ui.info(f"Modo virgin: VM '{opts.vm_name}' criada sem alterações adicionais.")
        else:
            ui.warn(
                f"IP de '{opts.vm_name}' não resolvido; bootstrap ignorado. "
                f"Execute '{opts.guest_id} bootstrap' quando a VM estiver online."
            )
            if opts.distro == "rocky":
                defaults.warn_x86_64_v3("Rocky Linux")
            if not opts.profile.is_empty():
                ui.err(
                    f"Provisionamento solicitado para '{opts.vm_name}' falhou: IP não resolvido."
                )
                return 1
    finally:
        _cleanup_image_cache(img_path, opts.keep_image)
    ui.ok(f"VM '{opts.vm_name}' ({opts.guest_id}) pronta para uso!")
    return 0
