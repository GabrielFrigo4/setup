"""Dynamic official OS ISO mirror resolver and checksum parser."""

from __future__ import annotations

import re
import urllib.request
from dataclasses import dataclass
from typing import Callable

SYSTEMS: tuple[str, ...] = (
    "alpine",
    "arch",
    "artix",
    "debian",
    "devuan",
    "dragonfly",
    "fedora",
    "freebsd",
    "netbsd",
    "openbsd",
    "void",
)


@dataclass(frozen=True)
class IsoSpec:
    """Resolved official ISO download URL and verification metadata."""

    system: str
    filename: str
    iso_url: str
    checksum_url: str
    algorithm: str = "sha256"
    checksum_mode: str = "bsd"


def fetch_text(url: str, timeout: float = 15.0) -> str:
    """Fetch UTF-8 text from URL using stdlib urllib."""
    req = urllib.request.Request(url, headers={"User-Agent": "Universal-Setup-ISO/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8", errors="ignore")


def _ver_key(token: str) -> tuple[int, ...]:
    """Convert dotted version numbers inside TOKEN into a sortable int tuple."""
    nums = [int(n) for n in re.findall(r"\d+", token)]
    return tuple(nums)


def _first_match(text: str, pattern: str) -> str:
    """Return the first regex match for PATTERN in TEXT, or empty string."""
    m = re.search(pattern, text)
    return m.group(0) if m else ""


def _highest_match(text: str, pattern: str) -> str:
    """Return the version-highest regex match for PATTERN in TEXT."""
    matches = sorted(set(re.findall(pattern, text)), key=_ver_key, reverse=True)
    return matches[0] if matches else ""


def resolve_iso(system: str, fetcher: Callable[[str], str] = fetch_text) -> IsoSpec:
    """Dynamically resolve the latest official ISO metadata for SYSTEM."""
    if system == "alpine":
        mirror = "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64"
        fn = _first_match(fetcher(mirror + "/"), r"alpine-virt-[0-9.]+-x86_64\.iso")
        url = f"{mirror}/{fn}" if fn else ""
        return IsoSpec(system, fn, url, f"{url}.sha256" if url else "", "sha256", "col1")

    if system == "arch":
        mirror = "https://geo.mirror.pkgbuild.com/iso/latest"
        fn = _first_match(fetcher(mirror + "/"), r"archlinux-[0-9.]+-x86_64\.iso")
        return IsoSpec(system, fn, f"{mirror}/{fn}" if fn else "", f"{mirror}/sha256sums.txt", "sha256", "col1")

    if system == "artix":
        mirror = "https://iso.artixlinux.org/iso"
        page = fetcher(mirror + "/")
        url = _first_match(page, r'https://[^"]*artix-base-openrc-[0-9]+-x86_64\.iso')
        fn = url.rsplit("/", 1)[-1] if url else _highest_match(page, r"artix-base-openrc-[0-9]+-x86_64\.iso")
        if not url and fn:
            url = f"https://mirrors.dotsrc.org/artix-linux/iso/{fn}"
        return IsoSpec(system, fn, url, f"{mirror}/sha256sums", "sha256", "col1")

    if system == "debian":
        mirror = "https://cdimage.debian.org/debian-cd/current/amd64/iso-cd"
        fn = _first_match(fetcher(mirror + "/"), r"debian-[0-9.]+-amd64-netinst\.iso")
        return IsoSpec(system, fn, f"{mirror}/{fn}" if fn else "", f"{mirror}/SHA256SUMS", "sha256", "col1")

    if system == "devuan":
        suite = ""
        for rel_url in (
            "http://deb.devuan.org/merged/dists/stable/Release",
            "https://pkgmaster.devuan.org/merged/dists/stable/Release",
        ):
            try:
                m = re.search(r"^Codename:\s*(\S+)", fetcher(rel_url), re.MULTILINE)
                if m:
                    suite = m.group(1)
                    break
            except OSError:
                continue
        if not suite:
            raise RuntimeError("Falha ao resolver dinamicamente a release stable do Devuan.")
        mirror = f"https://files.devuan.org/devuan_{suite}/installer-iso"
        fn = _first_match(fetcher(mirror + "/"), rf"devuan_{re.escape(suite)}_[0-9.]+_amd64_netinstall\.iso")
        return IsoSpec(system, fn, f"{mirror}/{fn}" if fn else "", f"{mirror}/SHA256SUMS.txt", "sha256", "col1")

    if system == "dragonfly":
        mirror = "https://mirror-master.dragonflybsd.org/iso-images"
        fn = _highest_match(fetcher(mirror + "/"), r"dfly-x86_64-[0-9.]+_REL\.iso")
        return IsoSpec(system, fn, f"{mirror}/{fn}" if fn else "", f"{mirror}/md5.txt", "md5", "bsd")

    if system == "fedora":
        page = fetcher("https://fedoraproject.org/server/download")
        url = _first_match(page, r'https://[^"]*Fedora-Server-netinst-x86_64-[^"]*\.iso')
        fn = url.rsplit("/", 1)[-1] if url else ""
        chk = _first_match(page, r'https://[^"]*Server-[^"]*-x86_64-CHECKSUM')
        return IsoSpec(system, fn, url, chk, "sha256", "bsd")

    if system == "freebsd":
        mirror = "https://download.freebsd.org/releases/amd64/amd64"
        rels = re.findall(r'href="([0-9]+\.[0-9]+)-RELEASE/"', fetcher(mirror + "/"))
        ver = sorted(set(rels), key=_ver_key, reverse=True)[0] if rels else ""
        fn = f"FreeBSD-{ver}-RELEASE-amd64-disc1.iso.xz" if ver else ""
        url = f"{mirror}/ISO-IMAGES/{ver}/{fn}" if ver else ""
        chk = f"{mirror}/ISO-IMAGES/{ver}/CHECKSUM.SHA256-FreeBSD-{ver}-RELEASE-amd64" if ver else ""
        return IsoSpec(system, fn, url, chk, "sha256", "bsd")

    if system == "netbsd":
        mirror = "https://cdn.netbsd.org/pub/NetBSD"
        ver = _highest_match(fetcher(mirror + "/"), r"NetBSD-[0-9.]+")
        fn = f"{ver}-amd64.iso" if ver else ""
        url = f"{mirror}/{ver}/images/{fn}" if ver else ""
        chk = f"{mirror}/{ver}/images/SHA512" if ver else ""
        return IsoSpec(system, fn, url, chk, "sha512", "bsd")

    if system == "openbsd":
        mirror = "https://cdn.openbsd.org/pub/OpenBSD"
        vers = sorted(set(re.findall(r"[0-9]+\.[0-9]+", fetcher(mirror + "/"))), key=_ver_key, reverse=True)
        for ver in vers:
            try:
                fn = _first_match(fetcher(f"{mirror}/{ver}/amd64/"), r"install[0-9]+\.iso")
            except OSError:
                continue
            if fn:
                return IsoSpec(system, fn, f"{mirror}/{ver}/amd64/{fn}", f"{mirror}/{ver}/amd64/SHA256", "sha256", "bsd")
        return IsoSpec(system, "", "", "", "sha256", "bsd")

    if system == "void":
        mirror = "https://repo-default.voidlinux.org/live/current"
        fn = _first_match(fetcher(mirror + "/"), r"void-live-x86_64-[0-9]+-base\.iso")
        return IsoSpec(system, fn, f"{mirror}/{fn}" if fn else "", f"{mirror}/sha256sum.txt", "sha256", "bsd")

    raise ValueError(f"Sistema desconhecido: {system} (use 'list').")


def extract_checksum(text: str, filename: str, mode: str) -> str:
    """Extract the expected hex digest for FILENAME from checksum file TEXT."""
    needle = f"({filename})" if mode == "bsd" else filename
    for line in text.splitlines():
        if needle in line:
            tokens = line.strip().split()
            if not tokens:
                continue
            return tokens[-1] if mode == "bsd" else tokens[0]
    return ""
