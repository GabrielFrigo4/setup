# ----------------------------------------------------------------
# Package: Zero-Touch VM Provisioning Core
# ----------------------------------------------------------------
"""Standalone Python 3.11+ stdlib core for Setup/common/vm provisioning."""

from __future__ import annotations

import sys
from pathlib import Path

_VM_DIR = str(Path(__file__).resolve().parents[1])
if _VM_DIR not in sys.path:
    sys.path.insert(0, _VM_DIR)

import _compat  # noqa: E402

MIN_PYTHON: tuple[int, int] = _compat.MIN_PYTHON
