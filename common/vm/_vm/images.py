# ----------------------------------------------------------------
# Module: Official Cloud & VM Image Resolver & Verifier
# ----------------------------------------------------------------
"""Dynamic upstream image resolution, checksum validation, and download."""

from __future__ import annotations

__lazy_modules__ = ["gzip", "hashlib", "lzma", "re", "shutil", "subprocess", "urllib.error", "urllib.request"]

import gzip
import hashlib
import lzma
import os
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

from . import _isa, defaults, ui

_CHUNK_SIZE = 1024 * 1024
_USAGE = (
    "Uso: images.sh [-n|--dry-run] [-o DIR] [-f raw|qcow2|vhd] [--version VER] "
    "[--fs ufs|zfs] [--distro debian|rocky|alpine] [--no-verify] <lx|fb|ob|nb|ix>"
)
_ALPINE_CLOUD_PRIMARY = "https://dl-cdn.alpinelinux.org/alpine"
_ALPINE_CLOUD_MIRROR = "https://cdn.alpinelinux.org"
_DEFAULT_VIRTIO_URL = (
    "https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/"
    "stable-virtio/virtio-win.iso"
)
_WIN_EVAL_PAGE = (
    "https://www.microsoft.com/en-us/evalcenter/download-windows-11-enterprise"
)


class HttpClient(Protocol):
    """Minimal HTTP operations protocol for upstream image resolution."""

    def fetch_text(
        self, url: str, timeout: int = 10, user_agent: str | None = None
    ) -> str:
        """Fetch response body text, returning empty string on failure."""

    def head_ok(self, url: str, timeout: int = 10) -> bool:
        """Return True when HEAD returns HTTP 200, 301, or 302."""

    def effective_url(
        self, url: str, timeout: int = 15, user_agent: str | None = None
    ) -> str:
        """Resolve redirects and return the final effective URL."""

    def download(
        self,
        url: str,
        dest_part: Path,
        timeout: int = 15,
        speed_limit: bool = True,
    ) -> bool:
        """Download a URL to dest_part, resuming when supported."""


class SystemHttpClient:
    """HTTP client preferring curl (resume, TLS store) with urllib fallback."""

    def __init__(self) -> None:
        self._curl = shutil.which("curl")

    def fetch_text(
        self, url: str, timeout: int = 10, user_agent: str | None = None
    ) -> str:
        """Fetch text via curl or urllib."""
        if self._curl:
            cmd = [
                self._curl,
                "-sL",
                "--connect-timeout",
                str(timeout),
                "--max-time",
                str(max(timeout * 2, 15)),
                "--retry",
                "3",
                "--retry-delay",
                "1",
            ]
            if user_agent:
                cmd.extend(["-A", user_agent])
            cmd.append(url)
            try:
                proc = subprocess.run(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                    check=False,
                )
                return proc.stdout if proc.returncode == 0 else ""
            except OSError:
                return ""
        headers = {"User-Agent": user_agent} if user_agent else {}
        req = urllib.request.Request(url, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read().decode("utf-8", errors="replace")
        except (urllib.error.URLError, OSError):
            return ""

    def head_ok(self, url: str, timeout: int = 10) -> bool:
        """Check whether HEAD responds with 200, 301, or 302."""
        if self._curl:
            try:
                proc = subprocess.run(
                    [self._curl, "-sLI", "--connect-timeout", str(timeout), url],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                    check=False,
                )
                return bool(re.search(r"HTTP/[0-9.]+ (200|301|302)", proc.stdout))
            except OSError:
                return False
        req = urllib.request.Request(url, method="HEAD")
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.status in (200, 301, 302)
        except (urllib.error.URLError, OSError):
            return False

    def effective_url(
        self, url: str, timeout: int = 15, user_agent: str | None = None
    ) -> str:
        """Follow redirects and return the final effective URL."""
        if self._curl:
            cmd = [
                self._curl,
                "-sLI",
                "--connect-timeout",
                "10",
                "--max-time",
                str(timeout),
                "-o",
                os.devnull,
                "-w",
                "%{url_effective}",
            ]
            if user_agent:
                cmd.extend(["-A", user_agent])
            cmd.append(url)
            try:
                proc = subprocess.run(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                    check=False,
                )
                return proc.stdout.strip() if proc.returncode == 0 else ""
            except OSError:
                return ""
        headers = {"User-Agent": user_agent} if user_agent else {}
        req = urllib.request.Request(url, headers=headers, method="HEAD")
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.geturl()
        except (urllib.error.URLError, OSError):
            return ""

    def download(
        self,
        url: str,
        dest_part: Path,
        timeout: int = 15,
        speed_limit: bool = True,
    ) -> bool:
        """Download URL to dest_part using curl or urllib."""
        if self._curl:
            cmd = [
                self._curl,
                "-fL",
                "--connect-timeout",
                str(timeout),
            ]
            if speed_limit:
                cmd.extend(["--speed-limit", "10240", "--speed-time", "30"])
            cmd.extend(
                ["--retry", "3", "--retry-delay", "2", "-C", "-", "-o", str(dest_part), url]
            )
            try:
                return subprocess.run(cmd, check=False).returncode == 0
            except OSError:
                return False
        try:
            with urllib.request.urlopen(url, timeout=timeout) as resp:
                with dest_part.open("wb") as handle:
                    shutil.copyfileobj(resp, handle, _CHUNK_SIZE)
            return True
        except (urllib.error.URLError, OSError):
            return False


@dataclass(frozen=True)
class ImageSpec:
    """Resolved upstream image descriptor."""

    guest: str
    arch: str
    fs: str
    img_name: str
    local_name: str
    img_url: str
    chk_url: str = ""
    alt_url: str = ""
    alt_chk_url: str = ""
    alg: str = "sha256"
    extra_name: str = ""
    extra_local: str = ""
    extra_url: str = ""

    @property
    def final_name(self) -> str:
        """Return the uncompressed local image filename."""
        name = self.local_name
        for suffix in (".xz", ".gz", ".zst"):
            if name.endswith(suffix):
                name = name[: -len(suffix)]
        return name


def version_key(text: str) -> list[tuple[int, int | str]]:
    """Return a portable natural-version sort key replacing sort -V."""
    parts = re.split(r"([0-9]+)", text)
    key: list[tuple[int, int | str]] = []
    for part in parts:
        if not part:
            continue
        if part.isdigit():
            key.append((0, int(part)))
        else:
            key.append((1, part))
    return key


def _highest_match(text: str, pattern: str) -> str:
    matches = re.findall(pattern, text)
    if not matches:
        return ""
    flat = [m if isinstance(m, str) else m[0] for m in matches]
    return max(flat, key=version_key)


def _resolve_alpine(
    arch: str, fmt: str, version: str, fs: str, client: HttpClient
) -> ImageSpec | None:
    """Resolve the newest official Alpine cloud image and SHA-512 checksum.

    Args:
        arch: Normalized target architecture (`amd64` or `arm64`).
        fmt: Requested disk format (`qcow2`, `vhd`, or `raw` mapped to `qcow2`).
        version: Optional branch (`X.Y`) or release (`X.Y.Z`), empty for latest.
        fs: Requested filesystem metadata passed through to `ImageSpec`.
        client: HTTP client used to fetch directory indexes.

    Returns:
        Resolved `ImageSpec` with mirror fallback, or `None` on failure.
    """
    norm = version.strip().lstrip("vV")
    if not norm:
        branch = "latest-stable"
        ver_re = r"[0-9]+\.[0-9]+\.[0-9]+"
    elif re.fullmatch(r"[0-9]+\.[0-9]+", norm):
        branch = f"v{norm}"
        ver_re = rf"{re.escape(norm)}\.[0-9]+"
    elif re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", norm):
        maj_min = ".".join(norm.split(".")[:2])
        branch = f"v{maj_min}"
        ver_re = re.escape(norm)
    else:
        ui.err(f"Versão Alpine inválida: '{version}' (use X.Y ou X.Y.Z).")
        return None
    rarch = "aarch64" if arch == "arm64" else "x86_64"
    ext = "vhd" if fmt == "vhd" else "qcow2"
    patterns = (
        rf"(?<![A-Za-z0-9_.-])alpine-{ver_re}-{rarch}-cloudinit-r[0-9]+\.{ext}(?![A-Za-z0-9_.-])",
        rf"(?<![A-Za-z0-9_.-])(?:nocloud|generic)_alpine-{ver_re}-{rarch}-uefi-cloudinit-r[0-9]+\.{ext}(?![A-Za-z0-9_.-])",
    )
    primary = f"{_ALPINE_CLOUD_PRIMARY}/{branch}/releases/cloud"
    mirror = f"{_ALPINE_CLOUD_MIRROR}/{branch}/releases/cloud"
    for active, fallback in ((primary, mirror), (mirror, primary)):
        listing = client.fetch_text(f"{active}/")
        if not listing:
            continue
        for pattern in patterns:
            img_name = _highest_match(listing, pattern)
            if img_name:
                return ImageSpec(
                    guest="lx",
                    arch=arch,
                    fs=fs,
                    img_name=img_name,
                    local_name=img_name,
                    img_url=f"{active}/{img_name}",
                    chk_url=f"{active}/{img_name}.sha512",
                    alt_url=f"{fallback}/{img_name}",
                    alt_chk_url=f"{fallback}/{img_name}.sha512",
                    alg="sha512",
                )
    ui.err(
        "Falha ao resolver dinamicamente a imagem oficial Alpine "
        f"({branch}/{rarch}.{ext})."
    )
    return None


def _resolve_linux(
    arch: str, fmt: str, distro: str, version: str, fs: str, client: HttpClient
) -> ImageSpec | None:
    distro_key = (distro or "debian").strip().lower()
    if distro_key == "alpine":
        return _resolve_alpine(arch, fmt, version, fs, client)
    if distro_key == "rocky":
        if not version:
            ok, reason = _isa.check_compat("rocky")
            if arch == "amd64" and not ok:
                ui.err(
                    f"Host incompatível com Rocky Linux atual ({reason}). "
                    "Escolha outra distro ou informe --version explicitamente."
                )
                return None
            body = client.fetch_text("https://dl.rockylinux.org/pub/rocky/")
            rver = _highest_match(body, r'href="([0-9]+)/"')
            if not rver:
                ui.err(
                    "Falha ao resolver dinamicamente a versão oficial do "
                    "Rocky Linux (use --version)."
                )
                return None
        else:
            rver = version
        rarch = "aarch64" if arch == "arm64" else "x86_64"
        base = f"https://dl.rockylinux.org/pub/rocky/{rver}/images/{rarch}"
        img_name = f"Rocky-{rver}-GenericCloud-Base.latest.{rarch}.qcow2"
        return ImageSpec(
            guest="lx",
            arch=arch,
            fs=fs,
            img_name=img_name,
            local_name=img_name,
            img_url=f"{base}/{img_name}",
            chk_url=f"{base}/CHECKSUM",
        )
    if distro_key != "debian":
        ui.err(f"Distro Linux inválida: '{distro}' (use debian, rocky ou alpine).")
        return None
    suite = version
    if not suite:
        rel = client.fetch_text("https://deb.debian.org/debian/dists/stable/Release")
        match = re.search(r"^Codename:\s*(\S+)", rel, re.MULTILINE)
        suite = match.group(1) if match else ""
        if not suite:
            ui.err(
                "Falha ao resolver dinamicamente a release stable do "
                "Debian (use --version)."
            )
            return None
    base = f"https://cloud.debian.org/images/cloud/{suite}/latest"
    listing = client.fetch_text(f"{base}/")
    pattern = rf"debian-[0-9]+-generic-{re.escape(arch)}\.{re.escape(fmt)}"
    img_name = _highest_match(listing, pattern)
    if not img_name:
        ui.err(
            "Falha ao resolver dinamicamente a imagem oficial Debian "
            f"({suite}/{arch}.{fmt})."
        )
        return None
    return ImageSpec(
        guest="lx",
        arch=arch,
        fs=fs,
        img_name=img_name,
        local_name=img_name,
        img_url=f"{base}/{img_name}",
        chk_url=f"{base}/SHA512SUMS",
        alg="sha512",
    )


def _resolve_freebsd(
    arch: str, fmt: str, version: str, fs: str, client: HttpClient
) -> ImageSpec | None:
    rel_base = "https://download.freebsd.org/releases/VM-IMAGES"
    ver = version
    if not ver:
        listing = client.fetch_text(f"{rel_base}/")
        ver = _highest_match(listing, r'href="([0-9]+\.[0-9]+-RELEASE)/"')
        if not ver:
            ui.err(
                "Falha ao resolver dinamicamente a versão oficial do "
                "FreeBSD (use --version)."
            )
            return None
    if not ver.endswith("-RELEASE"):
        ver = f"{ver}-RELEASE"
    fb_arch = "aarch64" if arch == "arm64" else arch
    dir_url = f"{rel_base}/{ver}/{fb_arch}/Latest"
    img_name = f"FreeBSD-{ver}-{fb_arch}-BASIC-CLOUDINIT-{fs}.{fmt}.xz"
    return ImageSpec(
        guest="fb",
        arch=arch,
        fs=fs,
        img_name=img_name,
        local_name=img_name,
        img_url=f"{dir_url}/{img_name}",
        chk_url=f"{dir_url}/CHECKSUM.SHA256",
    )


def _is_windows_host() -> bool:
    """Return True when resolving images for a Windows / Hyper-V host."""
    return (
        os.environ.get("DETECTED_OS") == "windows"
        or sys.platform == "win32"
        or bool(os.environ.get("MSYSTEM"))
    )


def _resolve_openbsd(
    arch: str, version: str, fs: str, client: HttpClient
) -> ImageSpec | None:
    mirror = "https://cdn.openbsd.org/pub/OpenBSD"
    efi = "BOOTAA64.EFI" if arch == "arm64" else "BOOTX64.EFI"
    use_iso = _is_windows_host()
    ver = version
    if not ver:
        listing = client.fetch_text(f"{mirror}/")
        candidates = sorted(
            set(re.findall(r"[0-9]+\.[0-9]+", listing)), key=version_key, reverse=True
        )
        for cand in candidates:
            sub_listing = client.fetch_text(f"{mirror}/{cand}/{arch}/")
            target_pat = (
                rf"cd{cand.replace('.', '')}\.iso" if use_iso else r"bsd\.rd"
            )
            if re.search(target_pat, sub_listing):
                ver = cand
                break
        if not ver:
            ui.err(
                "Falha ao resolver dinamicamente a versão oficial do "
                "OpenBSD (use --version)."
            )
            return None
    if use_iso:
        iso_name = f"cd{ver.replace('.', '')}.iso"
        return ImageSpec(
            guest="ob",
            arch=arch,
            fs=fs,
            img_name=iso_name,
            local_name=f"openbsd-{ver}-{arch}-{iso_name}",
            img_url=f"{mirror}/{ver}/{arch}/{iso_name}",
            chk_url=f"{mirror}/{ver}/{arch}/SHA256",
        )
    return ImageSpec(
        guest="ob",
        arch=arch,
        fs=fs,
        img_name="bsd.rd",
        local_name=f"openbsd-{ver}-{arch}-bsd.rd",
        img_url=f"{mirror}/{ver}/{arch}/bsd.rd",
        chk_url=f"{mirror}/{ver}/{arch}/SHA256",
        extra_name=efi,
        extra_local=f"openbsd-{ver}-{arch}-{efi}",
        extra_url=f"{mirror}/{ver}/{arch}/{efi}",
    )


def _resolve_netbsd(
    arch: str, version: str, fs: str, client: HttpClient
) -> ImageSpec | None:
    mirror = "https://cdn.netbsd.org/pub/NetBSD/images"
    alt_mirror = "https://ftp.netbsd.org/pub/NetBSD/images"
    ver = version
    if not ver:
        pattern = r"[0-9]+\.[0-9]+(?:\.[0-9]+)?"
        ver = _highest_match(client.fetch_text(f"{mirror}/"), pattern)
        if not ver:
            ver = _highest_match(client.fetch_text(f"{alt_mirror}/"), pattern)
        if not ver:
            ui.err(
                "Falha ao resolver dinamicamente a versão oficial do "
                "NetBSD (use --version)."
            )
            return None
    nb_arch = "evbarm-aarch64" if arch == "arm64" else arch
    img_name = f"NetBSD-{ver}-{nb_arch}-live.img.gz"
    return ImageSpec(
        guest="nb",
        arch=arch,
        fs=fs,
        img_name=img_name,
        local_name=img_name,
        img_url=f"{mirror}/{ver}/{img_name}",
        chk_url=f"{mirror}/{ver}/SHA512",
        alt_url=f"{alt_mirror}/{ver}/{img_name}",
        alt_chk_url=f"{alt_mirror}/{ver}/SHA512",
        alg="sha512",
    )


def _resolve_omnios(
    arch: str, fmt: str, version: str, fs: str, client: HttpClient
) -> ImageSpec | None:
    mirror = f"https://downloads.omnios.org/media/{version or 'stable'}"
    listing = client.fetch_text(f"{mirror}/")
    if fmt == "qcow2":
        name = _highest_match(listing, r"omnios-r[0-9]+[a-z]*\.cloud\.qcow2")
    else:
        name = _highest_match(listing, r"omnios-r[0-9]+[a-z]*\.cloud\.raw\.zst")
        if not name:
            name = _highest_match(listing, r"omnios-r[0-9]+[a-z]*\.bhyve\.zst")
    if not name:
        ui.err(f"Falha ao resolver dinamicamente a imagem oficial do OmniOS em {mirror}.")
        return None
    return ImageSpec(
        guest="ix",
        arch=arch,
        fs=fs,
        img_name=name,
        local_name=name,
        img_url=f"{mirror}/{name}",
        chk_url=f"{mirror}/{name}.sha256",
    )


def resolve_vm_image(
    guest: str,
    arch: str,
    fmt: str,
    distro: str = "debian",
    version: str = "",
    fs: str = "ufs",
    client: HttpClient | None = None,
) -> ImageSpec | None:
    """Resolve the official upstream ImageSpec for a guest ID."""
    http = client or SystemHttpClient()
    if guest == "lx":
        return _resolve_linux(arch, fmt, distro, version, fs, http)
    if guest == "fb":
        return _resolve_freebsd(arch, fmt, version, fs, http)
    if guest == "ob":
        return _resolve_openbsd(arch, version, fs, http)
    if guest == "nb":
        return _resolve_netbsd(arch, version, fs, http)
    if guest == "ix":
        return _resolve_omnios(arch, fmt, version, fs, http)
    ui.err(f"Guest desconhecido: {guest} (use lx, fb, ob, nb ou ix).")
    return None


def parse_checksum(text: str, filename: str) -> str | None:
    """Extract a hex digest matching filename from bare, GNU, or BSD checksum text."""
    hex_re = re.compile(r"^[0-9a-fA-F]{64,}$")
    bsd_marker = f"({filename})"
    for line in text.splitlines():
        fields = line.strip().split()
        if not fields:
            continue
        if len(fields) == 1 and hex_re.match(fields[0]):
            return fields[0].lower()
        target = fields[-1].lstrip("*")
        if target == filename or bsd_marker in line:
            for field in fields:
                if hex_re.match(field):
                    return field.lower()
    return None


def hash_file(path: Path, alg: str) -> str:
    """Compute a lowercase hex digest of path using hashlib."""
    digest = hashlib.new(alg)
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(_CHUNK_SIZE)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest().lower()


def verify_checksum(
    path: Path,
    filename: str,
    chk_url: str,
    alt_chk_url: str = "",
    alg: str = "sha256",
    verify: bool = True,
    client: HttpClient | None = None,
) -> bool:
    """Verify file integrity fail-closed against official checksum manifests."""
    if not verify or not chk_url:
        return True
    http = client or SystemHttpClient()
    expected = parse_checksum(http.fetch_text(chk_url), filename)
    if not expected and alt_chk_url:
        expected = parse_checksum(http.fetch_text(alt_chk_url), filename)
    if not expected:
        ui.err(
            f"Não foi possível obter o checksum {alg} oficial para {filename} "
            "(use --no-verify)."
        )
        return False
    actual = hash_file(path, alg)
    if actual != expected:
        ui.err(f"Checksum {alg} inválido para {filename}!")
        return False
    ui.ok(f"Checksum {alg} validado ({filename})!", stream=sys.stderr)
    return True


def decompress_image(dl_path: Path, final_path: Path) -> bool:
    """Decompress .xz, .gz, or .zst archives and remove the source archive."""
    if not dl_path.is_file() or dl_path == final_path:
        return True
    suffix = dl_path.suffix
    if suffix == ".xz":
        if shutil.which("unxz"):
            return subprocess.run(["unxz", "-T0", "-f", str(dl_path)], check=False).returncode == 0
        with lzma.open(dl_path, "rb") as src, final_path.open("wb") as dst:
            shutil.copyfileobj(src, dst, _CHUNK_SIZE)
        dl_path.unlink(missing_ok=True)
        return True
    if suffix == ".gz":
        tool = shutil.which("pigz") or shutil.which("gzip")
        if tool:
            return subprocess.run([tool, "-df", str(dl_path)], check=False).returncode == 0
        with gzip.open(dl_path, "rb") as src, final_path.open("wb") as dst:
            shutil.copyfileobj(src, dst, _CHUNK_SIZE)
        dl_path.unlink(missing_ok=True)
        return True
    if suffix == ".zst":
        if _compat.HAS_ZSTD:
            with _compat.open_zstd(dl_path, "rb") as src, final_path.open("wb") as dst:
                shutil.copyfileobj(src, dst, _CHUNK_SIZE)
            dl_path.unlink(missing_ok=True)
            return True
        if shutil.which("zstd"):
            return (
                subprocess.run(
                    ["zstd", "-T0", "-df", "--rm", str(dl_path)], check=False
                ).returncode
                == 0
            )
        if shutil.which("unzstd"):
            return (
                subprocess.run(["unzstd", "-f", "--rm", str(dl_path)], check=False).returncode
                == 0
            )
        ui.err(f"zstd não encontrado para extrair {dl_path}.")
        return False
    return True


def _try_rmdir(path: Path) -> None:
    try:
        path.rmdir()
    except OSError:
        pass


def ensure_image(
    guest: str,
    dest_dir: str = "",
    fmt: str = "",
    version: str = "",
    fs: str = "ufs",
    distro: str = "debian",
    verify: bool = True,
    dry_run: bool = False,
    client: HttpClient | None = None,
) -> str | None:
    """Validate or download an official VM image and return its local path."""
    if fs not in ("ufs", "zfs"):
        ui.err(f"Filesystem inválido '{fs}' (use ufs ou zfs).")
        return None
    if not fmt:
        fmt = "raw" if defaults.host_os() in ("freebsd", "illumos") else "qcow2"
    target_dir = Path(dest_dir or defaults.image_cache_dir())
    arch = defaults.host_arch()
    http = client or SystemHttpClient()
    spec = resolve_vm_image(guest, arch, fmt, distro, version, fs, http)
    if spec is None:
        return None
    final_path = target_dir / spec.final_name
    dl_path = target_dir / spec.local_name
    extra_path = (target_dir / spec.extra_local) if spec.extra_local else None
    if dry_run:
        detail = f"{arch}, fs={fs}" if guest == "fb" else arch
        ui.step(f"Dry-run imagem '{guest}' ({detail}): {spec.img_url}")
        if http.head_ok(spec.img_url):
            ui.ok(f"Imagem oficial verificada: {final_path}")
        else:
            ui.warn(
                "Sem conectividade para validar URL remota; "
                f"destino previsto: {final_path}"
            )
        return str(final_path)
    target_dir.mkdir(parents=True, exist_ok=True)
    if final_path.is_file() and (extra_path is None or extra_path.is_file()):
        return str(final_path)
    part_path = Path(f"{dl_path}.part")
    extra_part = Path(f"{extra_path}.part") if extra_path else None
    try:
        if not final_path.is_file():
            ui.step(
                f"Baixando imagem oficial '{guest}' ({spec.local_name})...",
                stream=sys.stderr,
            )
            if not http.download(spec.img_url, part_path):
                if not spec.alt_url:
                    return None
                part_path.unlink(missing_ok=True)
                if not http.download(spec.alt_url, part_path):
                    return None
            if not verify_checksum(
                part_path, spec.img_name, spec.chk_url, spec.alt_chk_url, spec.alg, verify, http
            ):
                return None
            os.replace(part_path, dl_path)
        if extra_path is not None and extra_part is not None and not extra_path.is_file():
            ui.step(
                f"Baixando bootloader UEFI oficial '{guest}' ({spec.extra_name})...",
                stream=sys.stderr,
            )
            if not http.download(spec.extra_url, extra_part, speed_limit=False):
                return None
            if not verify_checksum(
                extra_part, spec.extra_name, spec.chk_url, "", spec.alg, verify, http
            ):
                return None
            os.replace(extra_part, extra_path)
    finally:
        part_path.unlink(missing_ok=True)
        if extra_part is not None:
            extra_part.unlink(missing_ok=True)
        _try_rmdir(target_dir)
    if not decompress_image(dl_path, final_path):
        return None
    ui.ok(f"Imagem pronta em: {final_path}", stream=sys.stderr)
    return str(final_path)


def resolve_virtio_win_iso(
    dry_run: bool = False, client: HttpClient | None = None
) -> str | None:
    """Resolve or download the official Fedora virtio-win.iso."""
    cache_dir = Path(defaults.image_cache_dir())
    iso_path = cache_dir / "virtio-win.iso"
    url = os.environ.get("VIRTIO_WIN_ISO_URL", "") or _DEFAULT_VIRTIO_URL
    http = client or SystemHttpClient()
    if dry_run:
        if http.head_ok(url):
            ui.ok(f"virtio-win.iso oficial verificado: {url}", stream=sys.stderr)
        else:
            ui.warn(
                f"Sem conectividade para validar virtio-win.iso; URL prevista: {url}"
            )
        return str(iso_path)
    if iso_path.is_file():
        return str(iso_path)
    cache_dir.mkdir(parents=True, exist_ok=True)
    part_path = Path(f"{iso_path}.part")
    ui.step("Baixando drivers oficiais virtio-win.iso (Fedora)...", stream=sys.stderr)
    if not http.download(url, part_path, speed_limit=False):
        part_path.unlink(missing_ok=True)
        ui.err(f"Falha ao baixar virtio-win.iso de {url}.")
        return None
    os.replace(part_path, iso_path)
    return str(iso_path)


def resolve_windows_iso(
    iso_arg: str = "", dry_run: bool = False, client: HttpClient | None = None
) -> str | None:
    """Resolve a user-supplied or dynamic Microsoft Evaluation Windows ISO."""
    if iso_arg:
        if dry_run:
            ui.ok(f"ISO Windows informada via --iso: {iso_arg}", stream=sys.stderr)
            return iso_arg
        if not os.access(iso_arg, os.R_OK):
            ui.err(f"ISO Windows não encontrada ou ilegível: '{iso_arg}'.")
            return None
        return iso_arg
    cache_dir = Path(defaults.image_cache_dir())
    iso_path = cache_dir / "windows-eval-x64.iso"
    url = os.environ.get("WINDOWS_ISO_URL", "")
    http = client or SystemHttpClient()
    if not url:
        page = http.fetch_text(_WIN_EVAL_PAGE, timeout=10, user_agent="Mozilla/5.0")
        match = re.search(r"https://go\.microsoft\.com/fwlink/p/\?LinkID=[0-9]+", page)
        if match:
            url = http.effective_url(match.group(0), timeout=15, user_agent="Mozilla/5.0")
    if dry_run:
        if url:
            ui.ok(f"ISO Windows oficial resolvida dinamicamente: {url}", stream=sys.stderr)
        else:
            ui.warn(
                "Endpoint Microsoft Evaluation não retornou URL direta sem sessão; "
                "use --iso <caminho.iso> ou defina WINDOWS_ISO_URL."
            )
        return str(iso_path)
    if iso_path.is_file():
        return str(iso_path)
    if not url:
        ui.err(
            "Não foi possível resolver automaticamente a URL da ISO Windows oficial. "
            "Informe --iso <caminho.iso> ou defina WINDOWS_ISO_URL."
        )
        return None
    cache_dir.mkdir(parents=True, exist_ok=True)
    part_path = Path(f"{iso_path}.part")
    ui.step("Baixando ISO oficial Windows Evaluation...", stream=sys.stderr)
    if not http.download(url, part_path, speed_limit=False):
        part_path.unlink(missing_ok=True)
        ui.err(f"Falha ao baixar ISO Windows de {url}. Informe --iso <caminho.iso>.")
        return None
    os.replace(part_path, iso_path)
    return str(iso_path)


def run_cli(argv: list[str]) -> int:
    """Execute the images.sh CLI interface."""
    dry_run = False
    guest = ""
    dest_dir = ""
    req_ver = ""
    req_fs = "ufs"
    req_distro = "debian"
    verify = True
    fmt = ""
    idx = 0
    while idx < len(argv):
        arg = argv[idx]
        if arg in ("-n", "--dry-run"):
            dry_run = True
            idx += 1
        elif arg in ("-o", "--output"):
            if idx + 1 >= len(argv):
                ui.err("Opção -o requer diretório.")
                return 1
            dest_dir = argv[idx + 1]
            idx += 2
        elif arg in ("-f", "--format"):
            if idx + 1 >= len(argv):
                ui.err("Opção -f requer raw, qcow2 ou vhd.")
                return 1
            fmt = argv[idx + 1]
            idx += 2
        elif arg == "--version":
            if idx + 1 >= len(argv):
                ui.err("Opção --version requer versão.")
                return 1
            req_ver = argv[idx + 1]
            idx += 2
        elif arg == "--fs":
            if idx + 1 >= len(argv):
                ui.err("Opção --fs requer ufs ou zfs.")
                return 1
            req_fs = argv[idx + 1]
            idx += 2
        elif arg == "--distro":
            if idx + 1 >= len(argv):
                ui.err("Opção --distro requer debian, rocky ou alpine.")
                return 1
            req_distro = argv[idx + 1]
            idx += 2
        elif arg == "--no-verify":
            verify = False
            idx += 1
        elif arg in ("-h", "--help"):
            print(_USAGE)
            return 0
        elif arg.startswith("-"):
            ui.err(f"Opção desconhecida: {arg}")
            return 1
        else:
            guest = arg
            idx += 1
    if not guest:
        ui.err("Informe o guest: lx, fb, ob, nb ou ix.")
        return 1
    result = ensure_image(
        guest=guest,
        dest_dir=dest_dir,
        fmt=fmt,
        version=req_ver,
        fs=req_fs,
        distro=req_distro,
        verify=verify,
        dry_run=dry_run,
    )
    if result is None:
        return 1
    if not dry_run:
        print(result)
    return 0
