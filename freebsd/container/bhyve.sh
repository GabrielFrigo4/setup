#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: FreeBSD Bhyve Virtualization (Thin Wrapper -> flua)
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
exec /usr/libexec/flua "${_dir}/bhyve.lua" "$@"
