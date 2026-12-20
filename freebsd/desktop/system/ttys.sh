#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Base System Terminals (Thin Wrapper -> flua)
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
exec /usr/libexec/flua "${_dir}/ttys.lua" "$@"
