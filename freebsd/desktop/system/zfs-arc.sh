#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: ZFS ARC Dynamic Memory Limiter (Thin Wrapper -> flua)
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
exec /usr/libexec/flua "${_dir}/zfs-arc.lua" "$@"
