#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Ly TUI Display Manager (Thin Wrapper -> flua)
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
exec /usr/libexec/flua "${_dir}/ly.lua" "$@"
