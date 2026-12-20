"""CLI entrypoint for `python3 -B Setup/common/iso/_iso`."""

from __future__ import annotations

import sys
from pathlib import Path

if not __package__:
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
    from _iso.cli import main
else:
    from .cli import main

if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
