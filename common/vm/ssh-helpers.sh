#!/usr/bin/env sh
# ----------------------------------------------------------------
# Helpers: Shared VM SSH Known-Hosts & OpenBSD Post-Boot Config
# ----------------------------------------------------------------
set -eu

_vm_clean_known_hosts() {
	_host="${1:-}"
	_port="${2:-22}"
	[ -n "${_host}" ] || return 0
	_kg_bin="$(command -v ssh-keygen 2> "/dev/null" || true)"
	if [ -n "${USERPROFILE:-}" ] && [ -x "/c/Windows/System32/OpenSSH/ssh-keygen.exe" ]; then
		_kg_bin="/c/Windows/System32/OpenSSH/ssh-keygen.exe"
	fi
	[ -n "${_kg_bin}" ] || return 0
	_kh_win=""
	if [ -n "${USERPROFILE:-}" ]; then
		if command -v cygpath > "/dev/null" 2>&1; then
			_kh_win="$(cygpath -u "${USERPROFILE}" 2> "/dev/null" || printf '%s' "${USERPROFILE}")/.ssh/known_hosts"
		else
			_kh_win="${USERPROFILE}/.ssh/known_hosts"
		fi
	fi
	for _kh_file in "${HOME}/.ssh/known_hosts" "${_kh_win}"; do
		[ -n "${_kh_file}" ] && [ -f "${_kh_file}" ] || continue
		_kh_arg="${_kh_file}"
		command -v _win_path > "/dev/null" 2>&1 && _kh_arg="$(_win_path "${_kh_file}")"
		if [ "${_port}" != "22" ]; then
			MSYS2_ARG_CONV_EXCL="*" "${_kg_bin}" -f "${_kh_arg}" -R "[${_host}]:${_port}" > "/dev/null" 2>&1 || true
		else
			MSYS2_ARG_CONV_EXCL="*" "${_kg_bin}" -f "${_kh_arg}" -R "${_host}" > "/dev/null" 2>&1 || true
		fi
	done
}

_vm_postboot_openbsd() {
	_ob_user="${1:-openbsd}"
	_ob_ip="${2:-}"
	_ob_port="${3:-22}"
	_ob_server="${4:-${VM_SERVER:-0}}"
	_ob_rule="permit nopass %s as root"
	_ob_sudo="%s ALL=(ALL:ALL) NOPASSWD: ALL"
	if [ "${_ob_server}" = "1" ]; then
		_ob_rule="permit persist %s as root"
		_ob_sudo="%s ALL=(ALL:ALL) ALL"
	fi
	[ -n "${_ob_ip}" ] || return 0
	_vm_clean_known_hosts "${_ob_ip}" "${_ob_port}"
	_ob_ssh="ssh"
	_ob_key=""
	command -v _qemu_ssh_bin > "/dev/null" 2>&1 && _ob_ssh="$(_qemu_ssh_bin)"
	command -v _qemu_ssh_key_path > "/dev/null" 2>&1 && _ob_key="$(_qemu_ssh_key_path)"
	_ob_null="/dev/null"
	case "${_ob_ssh}" in *.exe|*.EXE) _ob_null="NUL" ;; esac
	_w=0
	while [ "${_w}" -lt 30 ]; do
		set -- -x -o ForwardX11=no -p "${_ob_port}" -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=no -o "UserKnownHostsFile=${_ob_null}" -o "GlobalKnownHostsFile=${_ob_null}" -o LogLevel=ERROR
		[ -n "${_ob_key}" ] && set -- "$@" -i "${_ob_key}" -o IdentitiesOnly=yes
		if MSYS2_ARG_CONV_EXCL="*" "${_ob_ssh}" "$@" "root@${_ob_ip}" \
			"printf '${_ob_rule}\n' '${_ob_user}' > /etc/doas.conf && chmod 0600 /etc/doas.conf && (command -v sudo > '/dev/null' 2>&1 || pkg_add -I sudo-- > '/dev/null' 2>&1 || pkg_add -I sudo > '/dev/null' 2>&1 || true) && (if command -v sudo > '/dev/null' 2>&1; then mkdir -p /etc/sudoers.d && printf '${_ob_sudo}\n' '${_ob_user}' > '/etc/sudoers.d/90-vm-${_ob_user}' && chmod 0440 '/etc/sudoers.d/90-vm-${_ob_user}'; fi) && (grep -q '^AcceptEnv COLORTERM' /etc/ssh/sshd_config || printf 'AcceptEnv COLORTERM TERM_PROGRAM RAW_TTY LC_RAW_TTY UNIVERSAL_RAW_TTY\n' >> /etc/ssh/sshd_config) && rcctl reload sshd" > "/dev/null" 2>&1; then
			return 0
		fi
		sleep 2
		_w=$((_w + 1))
	done
	return 1
}
