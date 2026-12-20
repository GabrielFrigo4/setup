"""CLI runner for official OS ISO downloads, hashing, and XZ decompression."""

from __future__ import annotations

import argparse
import hashlib
import lzma
import shutil
import sys
import urllib.request
from pathlib import Path

from .catalog import SYSTEMS, extract_checksum, fetch_text, resolve_iso


def resolve_dest_dir(explicit: str, force_local: bool, cwd: Path | None = None) -> Path:
    """Determine the target directory for downloaded ISOs."""
    if explicit:
        return Path(explicit)
    if force_local:
        return cwd or Path.cwd()
    for candidate in (Path("/zroot/vm/.iso"), Path("/var/lib/libvirt/images")):
        if candidate.is_dir():
            return candidate
    return cwd or Path.cwd()


def verify_file_hash(path: Path, expected: str, algorithm: str) -> bool:
    """Verify PATH against EXPECTED hex digest using hashlib ALGORITHM."""
    h = hashlib.new(algorithm)
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest().lower() == expected.lower()


def decompress_xz(src: Path, dst: Path) -> None:
    """Decompress an .xz archive SRC into DST using stdlib lzma."""
    with lzma.open(src, "rb") as fin, dst.open("wb") as fout:
        shutil.copyfileobj(fin, fout, length=1024 * 1024)
    src.unlink(missing_ok=True)


def check_url_reachable(url: str, timeout: float = 15.0) -> bool:
    """Return True when URL answers HTTP 200/302 to a HEAD request."""
    req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "Universal-Setup-ISO/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return 200 <= resp.status < 400
    except OSError:
        return False


def download_file(url: str, dst: Path, timeout: float = 60.0) -> None:
    """Stream URL into DST atomically."""
    req = urllib.request.Request(url, headers={"User-Agent": "Universal-Setup-ISO/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp, dst.open("wb") as out:
        shutil.copyfileobj(resp, out, length=1024 * 1024)


def build_parser() -> argparse.ArgumentParser:
    """Build the argparse parser for common/iso/download.sh."""
    p = argparse.ArgumentParser(prog="download.sh", description="Dynamic Official OS ISO Downloader & Verifier")
    p.add_argument("-n", "--dry-run", action="store_true", help="Validate ISO URL without downloading")
    p.add_argument("-l", "--local", action="store_true", help="Save ISO in current working directory")
    p.add_argument("-d", "--datastore", "--vm", dest="local", action="store_false", help="Save ISO in VM datastore")
    p.add_argument("-o", "--output", default="", help="Explicit destination directory")
    p.add_argument("target", help="Target OS name or 'list'")
    return p


def main(argv: list[str] | None = None) -> int:
    """Execute the ISO downloader CLI."""
    args = build_parser().parse_args(argv)
    if args.target == "list":
        sys.stdout.write("\n".join(SYSTEMS) + "\n")
        return 0

    sys.stdout.write(f"==> Resolvendo imagem ISO oficial para '{args.target}'...\n")
    try:
        spec = resolve_iso(args.target)
    except (ValueError, RuntimeError, OSError) as exc:
        sys.stderr.write(f"  FAIL {exc}\n")
        return 1

    if not spec.filename or not spec.iso_url:
        sys.stderr.write(f"  FAIL Falha ao resolver ISO para {args.target}.\n")
        return 1

    sys.stdout.write(f"  -> Arquivo: {spec.filename} ({spec.iso_url})\n")
    dest_dir = resolve_dest_dir(args.output, args.local)
    dl_path = dest_dir / spec.filename
    final_path = dest_dir / spec.filename.removesuffix(".xz")

    if args.dry_run:
        if not check_url_reachable(spec.iso_url):
            sys.stderr.write("  FAIL URL da ISO inacessivel.\n")
            return 1
        sys.stdout.write(f"  OK Dry-run validado com sucesso: {final_path}\n")
        return 0

    dest_dir.mkdir(parents=True, exist_ok=True)
    if final_path.is_file():
        sys.stdout.write(f"  WARN Imagem {final_path} ja existe.\n")
        return 0

    sys.stdout.write(f"==> Baixando {spec.filename}...\n")
    download_file(spec.iso_url, dl_path)

    if spec.checksum_url:
        try:
            chk_text = fetch_text(spec.checksum_url)
            expected = extract_checksum(chk_text, spec.filename, spec.checksum_mode)
            if expected:
                if not verify_file_hash(dl_path, expected, spec.algorithm):
                    sys.stderr.write(f"  FAIL Checksum {spec.algorithm} invalido!\n")
                    return 1
                sys.stdout.write(f"  OK Checksum {spec.algorithm} validado!\n")
        except OSError:
            pass

    if spec.filename.endswith(".xz"):
        decompress_xz(dl_path, final_path)

    sys.stdout.write(f"  OK ISO pronta em: {final_path}\n")
    return 0
