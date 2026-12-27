# ----------------------------------------------------------------
# Module: Guest Defaults, Platform & CPU Feature Detection
# ----------------------------------------------------------------
"""Guest metadata defaults, path discovery, and host environment checks."""

from __future__ import annotations

__lazy_modules__ = ["platform", "re", "shutil", "subprocess"]

import os
import platform
import re
import shutil
import subprocess
from pathlib import Path
from typing import TYPE_CHECKING

import _compat

if TYPE_CHECKING:
    from collections.abc import Mapping

from . import _isa, ui

VALID_GUESTS = ("lx", "fb", "ob", "nb", "ix", "wn", "mx", "ad")
CANONICAL_POOL_GUESTS = ("lx", "fb", "ob", "nb", "ix")
_X86_64_V3_FLAGS = ("avx2", "bmi1", "bmi2", "fma", "movbe", "f16c")

_NAME_DEFAULTS: Mapping[str, tuple[tuple[str, ...], str]] = _compat.frozen_mapping({
    "lx": (("LINUX_VM_NAME",), "debian"),
    "fb": (("FREEBSD_VM_NAME",), "freebsd"),
    "ob": (("OPENBSD_VM_NAME",), "openbsd"),
    "nb": (("NETBSD_VM_NAME",), "netbsd"),
    "ix": (("ILLUMOS_VM_NAME",), "omnios"),
    "wn": (("WINDOWS_VM_NAME",), "windows"),
    "mx": (("MACOS_VM_NAME",), "macos"),
    "ad": (("ANDROID_VM_NAME",), "android"),
})

_USER_DEFAULTS: Mapping[str, tuple[tuple[str, ...], str]] = _compat.frozen_mapping({
    "lx": (("LINUX_HOST_USER",), "debian"),
    "fb": (("FREEBSD_HOST_USER", "FREEBSD_USER"), "freebsd"),
    "ob": (("OPENBSD_HOST_USER", "OPENBSD_USER"), "openbsd"),
    "nb": (("NETBSD_HOST_USER", "NETBSD_USER"), "netbsd"),
    "ix": (("ILLUMOS_HOST_USER", "OMNIOS_USER"), "omnios"),
    "wn": (("WINDOWS_HOST_USER", "WINDOWS_USER"), "windows"),
    "mx": (("MACOS_HOST_USER", "MACOS_USER"), "macos"),
})

_IP_DEFAULTS: Mapping[str, tuple[tuple[str, ...], str]] = _compat.frozen_mapping({
    "lx": (("LINUX_HOST_IP",), "192.168.8.2"),
    "fb": (("FREEBSD_HOST_IP", "FREEBSD_IP"), "192.168.8.3"),
    "ob": (("OPENBSD_HOST_IP", "OPENBSD_IP"), "192.168.8.4"),
    "nb": (("NETBSD_HOST_IP", "NETBSD_IP"), "192.168.8.5"),
    "ix": (("ILLUMOS_HOST_IP", "OMNIOS_IP"), "192.168.8.6"),
    "wn": (("WINDOWS_HOST_IP", "WINDOWS_IP"), "192.168.8.7"),
    "mx": (("MACOS_HOST_IP", "MACOS_IP"), "192.168.8.8"),
})

_DMI_MARKERS = (
    "BHYVE",
    "bhyve",
    "QEMU",
    "KVM",
    "VirtualBox",
    "VMware",
    "Hyper-V",
    "Virtual Machine",
    "OpenBSD",
    "VMM",
    "NVMM",
    "Xen",
    "Bochs",
    "Parallels",
)


def _first_env(keys: tuple[str, ...], fallback: str) -> str:
    for key in keys:
        val = os.environ.get(key, "")
        if val:
            return val
    return fallback


def setup_root() -> Path:
    """Return the Setup repository root containing common/vm/_vm."""
    return Path(__file__).resolve().parents[3]


def vm_dir() -> Path:
    """Return the Setup/common/vm directory."""
    return Path(__file__).resolve().parents[1]


def host_os() -> str:
    """Return canonical host OS identifier."""
    override = os.environ.get("DETECTED_OS", "")
    if override:
        return override
    sysname = platform.system()
    if sysname.startswith("Linux"):
        return "linux"
    if sysname.startswith("FreeBSD"):
        return "freebsd"
    if sysname.startswith("DragonFly"):
        return "dragonfly"
    if sysname.startswith("OpenBSD"):
        return "openbsd"
    if sysname.startswith("NetBSD"):
        return "netbsd"
    if sysname.startswith("SunOS"):
        return "illumos"
    if sysname.startswith("Darwin"):
        return "macos"
    if sysname.startswith(("MINGW", "CYGWIN", "MSYS", "Windows")):
        return "windows"
    return "unknown"


def host_arch() -> str:
    """Return normalized host architecture (amd64 or arm64)."""
    machine = os.environ.get("SETUP_CPU_ARCH_OVERRIDE") or platform.machine() or "x86_64"
    if machine.lower() in ("arm64", "aarch64"):
        return "arm64"
    return "amd64"


def default_name(guest: str, distro: str = "") -> str:
    """Return the lowercase default VM instance name for a guest."""
    if guest == "lx":
        norm = distro.strip().lower()
        if norm == "rocky":
            return os.environ.get("ROCKY_VM_NAME", "") or "rocky"
        if norm == "almalinux":
            return os.environ.get("ALMALINUX_VM_NAME", "") or "almalinux"
        if norm == "fedora":
            return os.environ.get("FEDORA_VM_NAME", "") or "fedora"
        if norm == "alpine":
            return os.environ.get("ALPINE_VM_NAME", "") or "alpine"
        if norm == "arch":
            return os.environ.get("ARCH_VM_NAME", "") or "arch"
        if norm == "artix":
            return os.environ.get("ARTIX_VM_NAME", "") or "artix"
        if norm == "gentoo":
            return os.environ.get("GENTOO_VM_NAME", "") or "gentoo"
        if norm == "void":
            return os.environ.get("VOID_VM_NAME", "") or "void"
        if norm == "chimera":
            return os.environ.get("CHIMERA_VM_NAME", "") or "chimera"
        if norm == "devuan":
            return os.environ.get("DEVUAN_VM_NAME", "") or "devuan"
    spec = _NAME_DEFAULTS.get(guest)
    if spec is None:
        return ""
    return _first_env(spec[0], spec[1])


def default_user(guest: str, distro: str = "") -> str:
    """Return the default guest SSH user."""
    if guest == "lx":
        norm = distro.strip().lower()
        if norm == "rocky":
            return os.environ.get("ROCKY_HOST_USER", "") or "rocky"
        if norm == "almalinux":
            return os.environ.get("ALMALINUX_HOST_USER", "") or "almalinux"
        if norm == "fedora":
            return os.environ.get("FEDORA_HOST_USER", "") or "fedora"
        if norm == "alpine":
            return os.environ.get("ALPINE_HOST_USER", "") or "alpine"
        if norm == "arch":
            return os.environ.get("ARCH_HOST_USER", "") or "arch"
        if norm == "artix":
            return os.environ.get("ARTIX_HOST_USER", "") or "artix"
        if norm == "gentoo":
            return os.environ.get("GENTOO_HOST_USER", "") or "gentoo"
        if norm == "void":
            return os.environ.get("VOID_HOST_USER", "") or "void"
        if norm == "chimera":
            return os.environ.get("CHIMERA_HOST_USER", "") or "chimera"
        if norm == "devuan":
            return os.environ.get("DEVUAN_HOST_USER", "") or "devuan"
    spec = _USER_DEFAULTS.get(guest)
    if spec is None:
        return os.environ.get("USER", "") or "admin"
    return _first_env(spec[0], spec[1])


def default_ip(guest: str) -> str:
    """Return the canonical static IP for a guest, or empty string."""
    spec = _IP_DEFAULTS.get(guest)
    if spec is None:
        return ""
    return _first_env(spec[0], spec[1])


def default_gw() -> str:
    """Return the default host gateway IP."""
    return os.environ.get("LINUX_HOST_GATEWAY", "") or "192.168.8.1"


def image_cache_dir() -> str:
    """Return the preferred directory for downloaded VM base images."""
    explicit = os.environ.get("VM_IMAGE_CACHE", "")
    if explicit:
        return explicit
    if host_os() == "freebsd":
        zroot_iso = Path("/zroot/vm/.iso")
        if zroot_iso.is_dir() and os.access(zroot_iso, os.W_OK):
            return str(zroot_iso)
    xdg_cache = os.environ.get("XDG_CACHE_HOME", "") or str(Path.home() / ".cache")
    return os.path.join(xdg_cache, "vm-images")


def _win_to_posix_path(raw: str) -> str:
    """Translate a Windows drive path to an MSYS2 POSIX path when needed."""
    if os.name != "nt" and len(raw) >= 3 and raw[1] == ":" and raw[2] in ("\\", "/"):
        drive = raw[0].lower()
        rest = raw[2:].replace("\\", "/")
        return f"/{drive}{rest}"
    return raw


def _candidate_homes() -> list[Path]:
    """Return deduplicated user home directories across POSIX, Windows, and MSYS2."""
    raw_dirs: list[Path] = [Path.home()]
    userprofile = os.environ.get("USERPROFILE", "").strip()
    if userprofile:
        raw_dirs.append(Path(_win_to_posix_path(userprofile)))
    if os.name == "nt" or os.environ.get("MSYSTEM") or userprofile:
        user = os.environ.get("USERNAME", "") or os.environ.get("USER", "")
        if user:
            raw_dirs.append(Path(_win_to_posix_path(f"C:\\msys64\\home\\{user}")))
            if os.name != "nt":
                raw_dirs.append(Path(f"/home/{user}"))
    seen: set[str] = set()
    unique: list[Path] = []
    for directory in raw_dirs:
        key = str(directory)
        if key and key not in seen:
            seen.add(key)
            unique.append(directory)
    return unique


def find_ssh_pubkeys() -> list[str]:
    """Return all unique readable SSH public keys across candidate homes."""
    candidates: list[str] = [os.environ.get("VM_SSH_PUBKEY", "")]
    for home in _candidate_homes():
        candidates.extend(
            [
                str(home / ".ssh" / "id_ed25519.pub"),
                str(home / ".ssh" / "id_ecdsa.pub"),
                str(home / ".ssh" / "id_rsa.pub"),
            ]
        )
    keys: list[str] = []
    seen: set[str] = set()
    for candidate in candidates:
        if not candidate:
            continue
        path = Path(candidate)
        try:
            if path.is_file() and os.access(path, os.R_OK):
                with path.open("r", encoding="utf-8", errors="replace") as handle:
                    line = handle.readline().rstrip("\r\n").strip()
                if line and line not in seen:
                    seen.add(line)
                    keys.append(line)
        except OSError:
            continue
    return keys


def find_ssh_pubkey() -> str | None:
    """Return the first line of the highest-priority readable SSH public key."""
    keys = find_ssh_pubkeys()
    return keys[0] if keys else None


def find_vault_key() -> str | None:
    """Return the first readable Vault key path, or None."""
    candidates: list[str] = [os.environ.get("VAULT_KEY_PATH", "")]
    for home in _candidate_homes():
        candidates.extend(
            [
                str(home / ".config" / "vault" / "vault.key"),
                str(home / ".local" / "share" / "vault.key"),
                str(home / ".ssh" / "vault.key"),
                str(home / "vault.key"),
            ]
        )
    for candidate in candidates:
        if not candidate:
            continue
        if os.access(candidate, os.R_OK) and os.path.isfile(candidate):
            return candidate
    return None


def validate_share_dir(share_dir: str = "", mode: str = "rw") -> str | None:
    """Normalize a host share directory and reject writable host root mounts."""
    target = share_dir or os.environ.get("HOME", "")
    target = target.rstrip("/") or "/"
    if target == "/" and mode != "ro":
        ui.err(
            "Montagem em escrita da raiz '/' do host bloqueada por segurança. "
            "Use --share <dir> ou --share-ro <dir>."
        )
        return None
    return target


def _run_text(argv: list[str]) -> str:
    if not argv or shutil.which(argv[0]) is None:
        return ""
    try:
        proc = subprocess.run(
            argv,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            check=False,
        )
        return proc.stdout
    except OSError:
        return ""


def _read_text(path: str) -> str:
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError:
        return ""


def _is_wsl() -> bool:
    if os.environ.get("WSL_DISTRO_NAME") or os.environ.get("WSL_INTEROP"):
        return True
    first = _read_text("/proc/version").splitlines()[:1]
    return bool(first and re.search(r"[Mm]icrosoft|WSL", first[0]))


def _is_container(current_os: str) -> bool:
    if os.environ.get("SHELL_CONTEXT") == "container":
        return True
    if any(
        os.path.isfile(p)
        for p in ("/.dockerenv", "/run/.containerenv", "/run/host/container-manager")
    ) or os.environ.get("container"):
        return True
    if current_os == "freebsd":
        return _run_text(["sysctl", "-n", "security.jail.jailed"]).strip() == "1"
    if current_os == "linux":
        cgroup = _read_text("/proc/1/cgroup")
        if re.search(r"(docker|kubepods|lxc|podman|containerd|libpod)", cgroup):
            return True
        if shutil.which("systemd-detect-virt"):
            proc = subprocess.run(
                ["systemd-detect-virt", "-c"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            return proc.returncode == 0
    if current_os == "illumos":
        zone = _run_text(["zonename"]).strip()
        return bool(zone and zone != "global")
    return False


def _is_vm(current_os: str) -> bool:
    if current_os == "freebsd":
        guest = _run_text(["sysctl", "-n", "kern.vm_guest"]).strip()
        return guest not in ("", "none")
    if current_os == "macos":
        return _run_text(["sysctl", "-n", "kern.hv_vmm_present"]).strip() == "1"
    if current_os == "linux":
        if shutil.which("systemd-detect-virt"):
            proc = subprocess.run(
                ["systemd-detect-virt", "-v"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            if proc.returncode == 0:
                return True
        dmi = " ".join(
            _read_text(f).splitlines()[0]
            for f in (
                "/sys/class/dmi/id/product_name",
                "/sys/class/dmi/id/sys_vendor",
                "/sys/class/dmi/id/bios_vendor",
            )
            if _read_text(f)
        )
        if any(marker in dmi for marker in _DMI_MARKERS):
            return True
        return bool(re.search(r"\bhypervisor\b", _read_text("/proc/cpuinfo")))
    if current_os == "openbsd":
        dmi = _run_text(["sysctl", "-n", "hw.vendor", "hw.product"])
        return any(marker in dmi for marker in _DMI_MARKERS)
    if current_os == "netbsd":
        dmi = _run_text(
            [
                "sysctl",
                "-n",
                "machdep.hypervisor",
                "machdep.dmi.system-vendor",
                "machdep.dmi.system-product",
            ]
        )
        return any(marker in dmi for marker in _DMI_MARKERS)
    return False


def detect_virt_env() -> str:
    """Detect whether the host is bare-metal, vm, wsl, or container."""
    override = os.environ.get("SHELL_VIRT_ENV_OVERRIDE", "")
    if override:
        return override
    detected = os.environ.get("DETECTED_VIRT_ENV", "")
    if detected:
        return detected
    current_os = host_os()
    if _is_wsl():
        return "wsl"
    if _is_container(current_os):
        return "container"
    if _is_vm(current_os):
        return "vm"
    return "bare-metal"


def require_bare_metal(operation: str = "vm") -> bool:
    """Return True on bare-metal hosts; emit an error and return False otherwise."""
    venv = detect_virt_env()
    if venv != "bare-metal":
        ui.err(
            f"Operação '{operation}' bloqueada: ambiente '{venv}' detectado "
            "(VMs exigem bare-metal)."
        )
        return False
    return True


def cpu_flags() -> str:
    """Return normalized lowercase CPU feature flags across supported OSes."""
    return _isa.raw_cpu_flags()


def cpu_supports_x86_64_v3() -> bool:
    """Return True if host is non-x86_64, flags are unavailable, or all v3 flags exist."""
    host = _isa.detect_host_isa()
    if host.arch != "x86_64" or not host.known:
        return True
    return _isa.check_compat("rocky", host)[0]


def warn_x86_64_v3(label: str = "guest") -> None:
    """Warn on stderr when an x86_64 host lacks x86-64-v3 CPU features."""
    if cpu_supports_x86_64_v3():
        return
    ui.warn(
        "CPU x86_64 deste host não anuncia suporte x86-64-v3 "
        "(AVX2/BMI1/BMI2/FMA/MOVBE/F16C); a release mais recente de "
        f"'{label}' pode não inicializar aqui. Use --version com uma release "
        "compatível ou prefira Debian/Alpine."
    )


def find_qemu_img() -> str | None:
    """Resolve `qemu-img` (including `.exe` and standard Windows QEMU paths)."""
    for candidate in ("qemu-img", "qemu-img.exe"):
        found = shutil.which(candidate)
        if found:
            return found
    if host_os() == "windows":
        pf = os.environ.get("ProgramFiles", r"C:\Program Files")
        for path in (
            Path(pf) / "qemu" / "qemu-img.exe",
            Path(r"C:\Program Files\qemu\qemu-img.exe"),
            Path("/c/Program Files/qemu/qemu-img.exe"),
            Path("/ucrt64/bin/qemu-img.exe"),
            Path("/mingw64/bin/qemu-img.exe"),
        ):
            if path.is_file():
                return str(path)
    return None
