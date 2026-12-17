# ----------------------------------------------------------------
# Module: Per-Instance VM State Registry & IP Allocator
# ----------------------------------------------------------------
"""Atomic per-instance VM metadata persistence and pool IP allocation."""

from __future__ import annotations

__lazy_modules__ = ["tempfile"]

import os
import tempfile
from pathlib import Path

from . import defaults


def state_dir() -> Path:
    """Return the directory holding per-instance VM .env state files."""
    xdg_state = os.environ.get("XDG_STATE_HOME", "") or str(
        Path.home() / ".local" / "state"
    )
    return Path(xdg_state) / "shell" / "vms"


def state_save(
    name: str,
    guest: str,
    user: str,
    ip: str,
    port: str = "22",
    backend: str = "",
    distro: str = "",
) -> None:
    """Atomically write a VM instance `.env` state file.

    Args:
        name: VM instance name.
        guest: Short guest identifier (`lx`, `fb`, etc.).
        user: Default SSH login user.
        ip: Assigned IP address.
        port: SSH port string; defaults to `"22"`.
        backend: Host backend/OS identifier.
        distro: Optional Linux distro identifier persisted as `VM_DISTRO`.
    """
    directory = state_dir()
    try:
        directory.mkdir(parents=True, exist_ok=True)
    except OSError:
        return
    clean_distro = distro.replace("\r", "").replace("\n", "").strip().lower()
    payload = (
        f"VM_NAME={name}\n"
        f"VM_GUEST_ID={guest}\n"
        f"VM_USER={user}\n"
        f"VM_IP={ip}\n"
        f"VM_SSH_PORT={port or '22'}\n"
        f"VM_BACKEND={backend}\n"
        f"VM_DISTRO={clean_distro}\n"
    )
    target = directory / f"{name}.env"
    fd, tmp_path = tempfile.mkstemp(prefix=f".{name}.", suffix=".tmp", dir=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(payload)
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, target)
    except OSError:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass


def state_read(name: str, key: str) -> str:
    """Read a single key from a VM instance .env state file."""
    target = state_dir() / f"{name}.env"
    if not target.is_file():
        return ""
    try:
        with target.open("r", encoding="utf-8", errors="replace") as handle:
            for line in handle:
                stripped = line.rstrip("\r\n")
                if "=" not in stripped:
                    continue
                k, val = stripped.split("=", 1)
                if k == key:
                    return val
    except OSError:
        return ""
    return ""


def state_delete(name: str) -> None:
    """Remove a VM instance .env state file if present."""
    try:
        (state_dir() / f"{name}.env").unlink(missing_ok=True)
    except OSError:
        pass


def _used_ips() -> set[str]:
    used: set[str] = set()
    directory = state_dir()
    if not directory.is_dir():
        return used
    for entry in sorted(directory.glob("*.env")):
        if not entry.is_file():
            continue
        try:
            with entry.open("r", encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    stripped = line.rstrip("\r\n")
                    if stripped.startswith("VM_IP="):
                        val = stripped.split("=", 1)[1]
                        if val:
                            used.add(val)
                        break
        except OSError:
            continue
    return used


def alloc_ip(guest: str, name: str) -> str:
    """Allocate or reuse the static IP for a VM instance."""
    existing = state_read(name, "VM_IP")
    if existing:
        return existing
    used = _used_ips()
    canon = defaults.default_ip(guest)
    def_name = (
        defaults.default_name(guest) if guest in defaults.CANONICAL_POOL_GUESTS else ""
    )
    if name == def_name and canon and canon not in used:
        return canon
    for octet in range(10, 251):
        candidate = f"192.168.8.{octet}"
        if candidate not in used:
            return candidate
    return canon or "192.168.8.10"
