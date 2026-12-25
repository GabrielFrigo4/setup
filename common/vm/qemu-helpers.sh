#!/usr/bin/env sh
# ----------------------------------------------------------------
# Helpers: Cross-Platform QEMU Host, Win32 PID & TCP Utilities
# ----------------------------------------------------------------
set -eu

_is_win_host() { [ "${_os:-}" = "windows" ] || [ -n "${USERPROFILE:-}" ] || [ -n "${MSYSTEM:-}" ]; }

if _is_win_host; then
	for _qdir in "/c/Program Files/qemu" "/ucrt64/bin" "/mingw64/bin"; do
		[ -d "${_qdir}" ] && case ":${PATH}:" in *":${_qdir}:"*) ;; *) PATH="${PATH}:${_qdir}" ;; esac
	done
	export PATH
fi

_win_path() {
	if _is_win_host && command -v cygpath > "/dev/null" 2>&1; then
		cygpath -m "$1" 2> "/dev/null" || printf '%s' "$1"
	else
		printf '%s' "$1"
	fi
}

_is_pid_running() {
	_p="${1:-}"
	[ -n "${_p}" ] || return 1
	kill -0 "${_p}" 2> "/dev/null" && return 0
	if _is_win_host && command -v tasklist.exe > "/dev/null" 2>&1; then
		MSYS2_ARG_CONV_EXCL="*" tasklist.exe /FI "PID eq ${_p}" /NH 2> "/dev/null" | grep -Eq "(^|[[:space:]])${_p}([[:space:]]|$)"
		return $?
	fi
	return 1
}

_kill_pid() {
	_p="${1:-}"
	[ -n "${_p}" ] || return 0
	kill "${_p}" 2> "/dev/null" || {
		_is_win_host && command -v taskkill.exe > "/dev/null" 2>&1 && MSYS2_ARG_CONV_EXCL="*" taskkill.exe /F /PID "${_p}" > "/dev/null" 2>&1 || true
	}
}

_tcp_port_open() {
	_tp="${1:-}"
	[ -n "${_tp}" ] || return 1
	if _is_win_host || ! command -v nc > "/dev/null" 2>&1; then
		_py_tcp="$(command -v python3 2> "/dev/null" || command -v python 2> "/dev/null" || true)"
		if [ -n "${_py_tcp}" ]; then
			"${_py_tcp}" -B -c "import socket,sys; s=socket.socket(); s.settimeout(1); sys.exit(0 if s.connect_ex(('127.0.0.1',int(sys.argv[1])))==0 else 1)" "${_tp}" 2> "/dev/null"
			return $?
		fi
	fi
	command -v nc > "/dev/null" 2>&1 && nc -z -w 1 127.0.0.1 "${_tp}" > "/dev/null" 2>&1
}

_find_uefi_code() {
	for _p in \
		"/opt/homebrew/share/qemu/edk2-aarch64-code.fd" \
		"/opt/homebrew/share/qemu/edk2-x86_64-code.fd" \
		"/usr/local/share/qemu/edk2-x86_64-code.fd" \
		"/usr/pkg/share/qemu/edk2-x86_64-code.fd" \
		"/c/Program Files/qemu/share/edk2-x86_64-code.fd" \
		"/ucrt64/share/qemu/edk2-x86_64-code.fd" \
		"/mingw64/share/qemu/edk2-x86_64-code.fd" \
		"/usr/share/OVMF/OVMF_CODE.fd"; do
		[ -f "${_p}" ] && { echo "${_p}"; return 0; }
	done
	return 1
}

_qemu_ssh_bin() { [ -n "${USERPROFILE:-}" ] && [ -x "/c/Windows/System32/OpenSSH/ssh.exe" ] && printf '%s' "/c/Windows/System32/OpenSSH/ssh.exe" || printf '%s' "ssh"; }

_qemu_ssh_id_opt() {
	[ -n "${USERPROFILE:-}" ] || return 0
	_qwp="$(cygpath -u "${USERPROFILE}" 2> "/dev/null" || printf '%s' "${USERPROFILE}")"
	if [ -x "/c/Windows/System32/OpenSSH/ssh.exe" ]; then
		for _qwk in "${_qwp}/.ssh/id_ed25519" "${_qwp}/.ssh/id_ecdsa" "${_qwp}/.ssh/id_rsa"; do
			[ -f "${_qwk}" ] && { _qwwk="$(cygpath -m "${_qwk}" 2> "/dev/null" || printf '%s' "${_qwk}")"; printf '%s' "-i ${_qwwk} -o IdentitiesOnly=yes"; return 0; }
		done
	fi
}

_wait_qemu_ssh() {
	_w_user="$1"; _w_port="$2"; _w_max="${3:-64}"; _w=0
	_w_ssh="$(_qemu_ssh_bin)"
	_w_id="$(_qemu_ssh_id_opt)"
	while [ "${_w}" -lt "${_w_max}" ]; do
		# shellcheck disable=SC2086
		if "${_w_ssh}" -p "${_w_port}" ${_w_id} -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_w_user}@127.0.0.1" true > "/dev/null" 2>&1; then return 0; fi
		_is_running || { _ui_err "QEMU '${_vm_name}' encerrou durante boot."; return 1; }
		[ "${_w}" -gt 0 ] && [ $((_w % 8)) -eq 0 ] && _ui_sub "Aguardando SSH QEMU '${_vm_name}' (127.0.0.1:${_w_port}) [$((_w * 2))s]..."
		sleep 2; _w=$((_w + 1))
	done
	return 1
}
