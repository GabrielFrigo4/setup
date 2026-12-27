#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: Official Cloud & VM Image Downloader & Verifier
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"

case "${1:-}" in
	-h|--help)
		printf '%s\n' "Uso: images.sh [-n|--dry-run] [-o DIR] [-f raw|qcow2|vhd] [--version VER] [--fs ufs|zfs] [--distro debian|devuan|rocky|almalinux|fedora|alpine|arch|artix|gentoo|void|chimera] [--no-verify] <lx|fb|ob|nb|ix>"
		exit 0
		;;
esac

_vm_ensure_python3 || exit 1
exec env PYTHONPATH="${_setup_root}/common/vm" PYTHONDONTWRITEBYTECODE=1 PYTHONUTF8=1 PYTHONIOENCODING=utf-8 PYTHON_LAZY_IMPORTS=all "${_VM_PY:-python3}" -B -m _vm.cli images "$@"
