#!/usr/bin/env sh
# ----------------------------------------------------------------
# Entrypoint: Unified Zero-Touch VM Provisioner
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"

_vm_is_help=0
for _vm_arg in "$@"; do
	case "${_vm_arg}" in
		-h|--help) _vm_is_help=1; break ;;
	esac
done

if [ "$#" -lt 1 ]; then
	_ui_err "Uso: vm-create.sh <lx|fb|ob|nb|ix|wn|mx|ad> [--name N] [--distro debian|devuan|rocky|almalinux|fedora|alpine|arch|artix|gentoo|void|chimera] [--ram 2G] [--cpus 2] [--disk 20G] [--none|--shell|--setup|--with=SPEC] [--gui|-g|--cli] [--dry-run]"
	exit 1
fi

if [ "${_vm_is_help}" -eq 0 ]; then
	_vm_require_bare_metal "vm-create (${1})" || exit 1
fi

_vm_ensure_python3 || exit 1
exec env PYTHONPATH="${_setup_root}/common/vm" PYTHONDONTWRITEBYTECODE=1 PYTHONUTF8=1 PYTHONIOENCODING=utf-8 PYTHON_LAZY_IMPORTS=all "${_VM_PY:-python3}" -B -m _vm.cli create "$@"
