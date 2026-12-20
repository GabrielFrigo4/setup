#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: Dynamic Official OS ISO Downloader (Thin Wrapper -> py)
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
exec python3 -B "${_dir}/_iso" "$@"
