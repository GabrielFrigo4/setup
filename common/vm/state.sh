#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Per-Instance VM State Registry & Dynamic IP Allocator
# ----------------------------------------------------------------
set -eu

_vm_state_dir() {
	printf '%s\n' "${XDG_STATE_HOME:-${HOME}/.local/state}/shell/vms"
}

_vm_state_save() {
	_st_name="$1"; _st_guest="$2"; _st_user="$3"; _st_ip="$4"; _st_port="${5:-22}"; _st_backend="${6:-}"
	_st_dir="$(_vm_state_dir)"
	mkdir -p "${_st_dir}" 2> "/dev/null" || return 0
	cat <<- EOF >| "${_st_dir}/${_st_name}.env"
	VM_NAME=${_st_name}
	VM_GUEST_ID=${_st_guest}
	VM_USER=${_st_user}
	VM_IP=${_st_ip}
	VM_SSH_PORT=${_st_port}
	VM_BACKEND=${_st_backend}
	EOF
}

_vm_state_read() {
	_st_name="$1"; _st_key="$2"
	_st_file="$(_vm_state_dir)/${_st_name}.env"
	[ -f "${_st_file}" ] || return 0
	awk -F= -v k="${_st_key}" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "${_st_file}"
}

_vm_state_delete() {
	_st_name="$1"
	rm -f "$(_vm_state_dir)/${_st_name}.env" 2> "/dev/null" || true
}

_vm_alloc_ip() {
	_a_guest="$1"
	_a_name="$2"
	_a_existing="$(_vm_state_read "${_a_name}" "VM_IP")"
	if [ -n "${_a_existing}" ]; then
		printf '%s\n' "${_a_existing}"
		return 0
	fi
	_a_def_name=""
	case "${_a_guest}" in
		lx) _a_def_name="${LINUX_VM_NAME:-debian}" ;;
		fb) _a_def_name="${FREEBSD_VM_NAME:-FreeBSD}" ;;
		ob) _a_def_name="${OPENBSD_VM_NAME:-OpenBSD}" ;;
		nb) _a_def_name="${NETBSD_VM_NAME:-NetBSD}" ;;
		il) _a_def_name="${ILLUMOS_VM_NAME:-OmniOS}" ;;
	esac
	_a_used=" "
	_a_dir="$(_vm_state_dir)"
	if [ -d "${_a_dir}" ]; then
		for _f in "${_a_dir}"/*.env; do
			[ -f "${_f}" ] || continue
			_u_ip="$(awk -F= '$1 == "VM_IP" { print $2; exit }' "${_f}")"
			[ -n "${_u_ip}" ] && _a_used="${_a_used}${_u_ip} "
		done
	fi
	_a_canon="$(_vm_default_ip "${_a_guest}")"
	if [ "${_a_name}" = "${_a_def_name}" ] && [ -n "${_a_canon}" ]; then
		case "${_a_used}" in
			*" ${_a_canon} "*) ;;
			*) printf '%s\n' "${_a_canon}"; return 0 ;;
		esac
	fi
	_a_oct=10
	while [ "${_a_oct}" -le 250 ]; do
		_a_cand="192.168.8.${_a_oct}"
		case "${_a_used}" in
			*" ${_a_cand} "*) ;;
			*) printf '%s\n' "${_a_cand}"; return 0 ;;
		esac
		_a_oct=$(( _a_oct + 1 ))
	done
	printf '%s\n' "${_a_canon:-192.168.8.10}"
}
