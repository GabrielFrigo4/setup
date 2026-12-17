# ----------------------------------------------------------------
# Module: Semantic UI Emission & Interactive Prompt Contract
# ----------------------------------------------------------------
"""Terminal status emission and 4-step interactive prompt helpers."""

from __future__ import annotations

import os
import sys
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from typing import TextIO

_ESC = "\x1b"
_RESET = f"{_ESC}[0m"
_CYAN = f"{_ESC}[1;36m"
_BLUE = f"{_ESC}[1;34m"
_GREEN = f"{_ESC}[1;32m"
_YELLOW = f"{_ESC}[1;33m"
_RED = f"{_ESC}[1;31m"
_MAGENTA = f"{_ESC}[1;35m"
_RAW_TTY_TRUE = ("1", "true", "yes")
_RAW_TTY_FALSE = ("0", "false", "no")
_RAW_TERM_PREFIXES = ("cons25", "wvt25", "wsvt")


def _has_color(stream: TextIO) -> bool:
    if os.environ.get("NO_COLOR"):
        return False
    if os.environ.get("CLICOLOR") == "0":
        return False
    if os.environ.get("TERM", "") in ("", "dumb"):
        return False
    try:
        return stream.isatty()
    except OSError:
        return False


def _has_icons(stream: TextIO) -> bool:
    """Return whether Unicode icons and emojis are permitted on STREAM.

    Args:
        stream: Target text stream to inspect.

    Returns:
        `True` on color-capable PTYs when raw-TTY guards and `NO_ICONS` are off.
    """
    if not _has_color(stream) or os.environ.get("NO_ICONS"):
        return False
    if os.environ.get("FORCE_RAW_TTY", "") in _RAW_TTY_TRUE:
        return False
    flags = (
        os.environ.get("RAW_TTY", ""),
        os.environ.get("LC_RAW_TTY", ""),
        os.environ.get("UNIVERSAL_RAW_TTY", ""),
    )
    if any(flag in _RAW_TTY_FALSE for flag in flags):
        return True
    if any(flag in _RAW_TTY_TRUE for flag in flags):
        return False
    term = os.environ.get("TERM", "")
    if term == "linux" or term.startswith(_RAW_TERM_PREFIXES):
        return False
    if len(term) >= 3 and term.startswith("vt") and term[2].isdigit():
        return False
    return True


def _emit(
    color: str,
    tty_prefix: str,
    plain_prefix: str,
    message: str,
    stream: TextIO,
) -> None:
    if _has_icons(stream):
        stream.write(f"{color}{tty_prefix}{_RESET} {message}\n")
    elif _has_color(stream):
        stream.write(f"{color}{plain_prefix}{_RESET} {message}\n")
    else:
        stream.write(f"{plain_prefix} {message}\n")
    stream.flush()


def step(message: str, stream: TextIO | None = None) -> None:
    """Emit a primary step header."""
    _emit(_CYAN, "==>", "==>", message, stream or sys.stdout)


def sub(message: str, stream: TextIO | None = None) -> None:
    """Emit a secondary sub-step line."""
    _emit(_BLUE, "  ↳", "  ->", message, stream or sys.stdout)


def ok(message: str, stream: TextIO | None = None) -> None:
    """Emit a success status line."""
    _emit(_GREEN, "  ✅", "  OK", message, stream or sys.stdout)


def warn(message: str, stream: TextIO | None = None) -> None:
    """Emit a warning status line to stderr by default."""
    _emit(_YELLOW, "  ⚠️ ", "  WARN", message, stream or sys.stderr)


def err(message: str, stream: TextIO | None = None) -> None:
    """Emit an error status line to stderr by default."""
    _emit(_RED, "  ❌", "  FAIL", message, stream or sys.stderr)


def info(message: str, stream: TextIO | None = None) -> None:
    """Emit an informational status line."""
    _emit(_MAGENTA, "  ℹ️ ", "  INFO", message, stream or sys.stdout)


def _forced_interactive() -> bool:
    return (
        os.environ.get("UI_FORCE_INTERACTIVE", "0") == "1"
        or os.environ.get("HYP_FORCE_INTERACTIVE", "0") == "1"
    )


def _stdin_is_tty() -> bool:
    try:
        return sys.stdin.isatty()
    except OSError:
        return False


def _stderr_is_tty() -> bool:
    try:
        return sys.stderr.isatty()
    except OSError:
        return False


def has_tty() -> bool:
    """Return True when /dev/tty can be opened for reading and writing."""
    try:
        fd = os.open("/dev/tty", os.O_RDWR)
    except OSError:
        return False
    os.close(fd)
    return True


def is_interactive() -> bool:
    """Return True when a safe interactive prompt channel is available."""
    if _forced_interactive():
        return True
    if not _stdin_is_tty():
        return False
    return has_tty() or _stderr_is_tty()


def _read_line(reader: TextIO, default: str) -> str:
    raw = reader.readline()
    if raw == "":
        return default
    return raw.rstrip("\r\n")


def prompt(message: str, default: str = "") -> tuple[bool, str]:
    """Prompt the user without polluting stdout; return (answered, value)."""
    if _forced_interactive():
        sys.stderr.write(message)
        sys.stderr.flush()
        answer = _read_line(sys.stdin, default)
        if not _stdin_is_tty():
            sys.stderr.write("\n")
            sys.stderr.flush()
        return True, answer
    if _stdin_is_tty() and has_tty():
        try:
            with open("/dev/tty", "r+", encoding="utf-8", errors="replace") as tty:
                tty.write(message)
                tty.flush()
                return True, _read_line(tty, default)
        except OSError:
            pass
    if _stdin_is_tty() and _stderr_is_tty():
        sys.stderr.write(message)
        sys.stderr.flush()
        return True, _read_line(sys.stdin, default)
    return False, default


def confirm(message: str = "Confirmar?") -> bool:
    """Ask a yes/no confirmation question defaulting to no."""
    answered, answer = prompt(f"{message} [s/N]: ", "n")
    if not answered:
        return False
    return answer.strip().lower() in ("s", "y")
