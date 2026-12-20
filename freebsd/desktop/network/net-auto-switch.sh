#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: FreeBSD Interface Failover (Thin Wrapper -> flua)
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
exec /usr/libexec/flua "${_dir}/net-auto-switch.lua" "$@"
