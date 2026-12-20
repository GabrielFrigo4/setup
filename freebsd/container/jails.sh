#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: FreeBSD Native Jails Subsystem (Thin Wrapper -> flua)
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
exec /usr/libexec/flua "${_dir}/jails.lua" "$@"
