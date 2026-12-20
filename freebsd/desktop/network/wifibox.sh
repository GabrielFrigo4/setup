#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Wifibox Driver Guest (Thin Wrapper -> flua)
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
exec /usr/libexec/flua "${_dir}/wifibox.lua" "$@"
