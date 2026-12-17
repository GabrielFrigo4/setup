#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Per-Instance VM State Registry & Dynamic IP Allocator
# ----------------------------------------------------------------
set -eu

_vm_state_dir() {
	_vm_py state dir
}

_vm_state_save() {
	_vm_py state save "$1" "$2" "$3" "$4" "${5:-22}" "${6:-}" "${7:-}"
}

_vm_state_read() {
	_vm_py state read "$1" "$2"
}

_vm_state_delete() {
	_vm_py state delete "$1"
}

_vm_alloc_ip() {
	_vm_py state alloc-ip "$1" "$2"
}
