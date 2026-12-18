# ----------------------------------------------------------------
# Module: Semantic UI Emission & Interactive Prompt Contract
# ----------------------------------------------------------------
"""Terminal status emission delegated to ``_ui`` and 4-step interactive prompts."""

from __future__ import annotations

import os
import sys
from typing import TYPE_CHECKING

import _ui
from _ui import (
    OS_ICONS,
    STATUS_ASCII,
    STATUS_GLYPHS,
    banner,
    emit,
    err,
    has_color,
    has_icons,
    info,
    ok,
    os_icon,
    step,
    sub,
    ui_tier,
    warn,
)

if TYPE_CHECKING:
    from typing import TextIO

_has_color = has_color
_has_icons = has_icons
_emit = emit

__all__ = [
    "OS_ICONS",
    "STATUS_ASCII",
    "STATUS_GLYPHS",
    "banner",
    "confirm",
    "emit",
    "err",
    "has_color",
    "has_icons",
    "has_tty",
    "info",
    "is_interactive",
    "ok",
    "os_icon",
    "prompt",
    "step",
    "sub",
    "ui_tier",
    "warn",
]


def _forced_interactive() -> bool:
    """Return whether interactive prompt mode is forced via environment flags."""
    return (
        os.environ.get("UI_FORCE_INTERACTIVE", "0") == "1"
        or os.environ.get("HYP_FORCE_INTERACTIVE", "0") == "1"
    )


def _stdin_is_tty() -> bool:
    """Return whether standard input is attached to a TTY."""
    try:
        return sys.stdin.isatty()
    except OSError:
        return False


def _stderr_is_tty() -> bool:
    """Return whether standard error is attached to a TTY."""
    try:
        return sys.stderr.isatty()
    except OSError:
        return False


def has_tty() -> bool:
    """Return True when ``/dev/tty`` can be opened for reading and writing."""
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
    """Read a single stripped line from ``reader``, returning ``default`` on EOF.

    Args:
        reader: Input text stream.
        default: Value returned when ``reader`` yields an empty string.

    Returns:
        Line text without trailing CR/LF characters, or ``default``.
    """
    raw = reader.readline()
    if raw == "":
        return default
    return raw.rstrip("\r\n")


def prompt(message: str, default: str = "") -> tuple[bool, str]:
    """Prompt the user without polluting stdout.

    Args:
        message: Prompt text emitted to ``/dev/tty`` or ``sys.stderr``.
        default: Fallback value returned on EOF or non-interactive execution.

    Returns:
        Tuple ``(answered, value)`` indicating whether input was collected.
    """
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
    """Ask a yes/no confirmation question defaulting to no.

    Args:
        message: Confirmation prompt prefix.

    Returns:
        ``True`` only when the user answers ``s`` or ``y`` (case-insensitive).
    """
    answered, answer = prompt(f"{message} [s/N]: ", "n")
    if not answered:
        return False
    return answer.strip().lower() in ("s", "y")


_UI_MODULE = _ui
