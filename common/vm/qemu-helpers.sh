#!/usr/bin/env sh
# ----------------------------------------------------------------
# Helpers: Cross-Platform QEMU Host, Win32 PID & TCP Utilities
# ----------------------------------------------------------------
set -eu

_is_win_host() { [ "${_os:-}" = "windows" ] || [ -n "${USERPROFILE:-}" ] || [ -n "${MSYSTEM:-}" ]; }

if _is_win_host; then
	_pf_qemu=""
	if [ -n "${ProgramFiles:-}" ] && command -v cygpath > "/dev/null" 2>&1; then
		_pf_qemu="$(cygpath -u "${ProgramFiles}" 2> "/dev/null" || true)/qemu"
	fi
	for _qdir in "/c/Program Files/qemu" "/ucrt64/bin" "/mingw64/bin" "/clang64/bin" "${_pf_qemu}"; do
		[ -n "${_qdir}" ] && [ -d "${_qdir}" ] && case ":${PATH}:" in *":${_qdir}:"*) ;; *) PATH="${PATH}:${_qdir}" ;; esac
	done
	export PATH
fi

_resolve_qemu_tool() {
	_rqt_base="${1:-}"
	[ -n "${_rqt_base}" ] || return 1
	if _is_win_host; then
		_rqt_found="$(command -v "${_rqt_base}.exe" 2> "/dev/null" || true)"
		[ -n "${_rqt_found}" ] && { printf '%s\n' "${_rqt_found}"; return 0; }
		_rqt_pf=""
		if [ -n "${ProgramFiles:-}" ] && command -v cygpath > "/dev/null" 2>&1; then
			_rqt_pf="$(cygpath -u "${ProgramFiles}" 2> "/dev/null" || true)/qemu"
		fi
		for _rqt_dir in "/c/Program Files/qemu" "/ucrt64/bin" "/mingw64/bin" "/clang64/bin" "${_rqt_pf}"; do
			[ -n "${_rqt_dir}" ] && [ -x "${_rqt_dir}/${_rqt_base}.exe" ] && { printf '%s\n' "${_rqt_dir}/${_rqt_base}.exe"; return 0; }
		done
		printf '%s\n' "${_rqt_base}.exe"
		return 0
	fi
	command -v "${_rqt_base}" 2> "/dev/null" || printf '%s\n' "${_rqt_base}"
}

_qemu_img_bin() {
	_resolve_qemu_tool "qemu-img"
}

_win_path() {
	if _is_win_host; then
		if command -v cygpath > "/dev/null" 2>&1; then
			cygpath -m "$1" 2> "/dev/null" || printf '%s' "$1" | tr '\\' '/'
		else
			printf '%s' "$1" | tr '\\' '/'
		fi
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
	_fuc_pf=""
	if _is_win_host && [ -n "${ProgramFiles:-}" ] && command -v cygpath > "/dev/null" 2>&1; then
		_fuc_pf="$(cygpath -u "${ProgramFiles}" 2> "/dev/null" || true)/qemu/share"
	fi
	if [ "${_arch:-}" = "arm64" ] || [ "${_arch:-}" = "aarch64" ]; then
		for _p in \
			"/opt/homebrew/share/qemu/edk2-aarch64-code.fd" \
			"/usr/local/share/qemu/edk2-aarch64-code.fd" \
			"/usr/pkg/share/qemu/edk2-aarch64-code.fd" \
			"/c/Program Files/qemu/share/edk2-aarch64-code.fd" \
			"${_fuc_pf:+${_fuc_pf}/edk2-aarch64-code.fd}" \
			"/ucrt64/share/qemu/edk2-aarch64-code.fd" \
			"/mingw64/share/qemu/edk2-aarch64-code.fd" \
			"/usr/share/AAVMF/AAVMF_CODE.fd"; do
			[ -n "${_p}" ] && [ -f "${_p}" ] && { echo "${_p}"; return 0; }
		done
		return 1
	fi
	for _p in \
		"/opt/homebrew/share/qemu/edk2-x86_64-code.fd" \
		"/usr/local/share/qemu/edk2-x86_64-code.fd" \
		"/usr/pkg/share/qemu/edk2-x86_64-code.fd" \
		"/c/Program Files/qemu/share/edk2-x86_64-code.fd" \
		"${_fuc_pf:+${_fuc_pf}/edk2-x86_64-code.fd}" \
		"/ucrt64/share/qemu/edk2-x86_64-code.fd" \
		"/mingw64/share/qemu/edk2-x86_64-code.fd" \
		"/usr/share/OVMF/OVMF_CODE.fd"; do
		[ -n "${_p}" ] && [ -f "${_p}" ] && { echo "${_p}"; return 0; }
	done
	return 1
}

_qemu_ssh_bin() {
	if [ -n "${USERPROFILE:-}" ]; then
		_qsb_sr=""
		if [ -n "${SYSTEMROOT:-}" ] && command -v cygpath > "/dev/null" 2>&1; then
			_qsb_sr="$(cygpath -u "${SYSTEMROOT}" 2> "/dev/null" || true)/System32/OpenSSH/ssh.exe"
		fi
		for _qsb_cand in "/c/Windows/System32/OpenSSH/ssh.exe" "${_qsb_sr}"; do
			[ -n "${_qsb_cand}" ] && [ -x "${_qsb_cand}" ] && { printf '%s' "${_qsb_cand}"; return 0; }
		done
	fi
	printf '%s' "ssh"
}

_qemu_ssh_key_path() {
	[ -n "${USERPROFILE:-}" ] || return 0
	_qsk_bin="$(_qemu_ssh_bin)"
	case "${_qsk_bin}" in
		*OpenSSH/ssh.exe) ;;
		*) return 0 ;;
	esac
	if command -v cygpath > "/dev/null" 2>&1; then
		_qwp="$(cygpath -u "${USERPROFILE}" 2> "/dev/null" || printf '%s' "${USERPROFILE}")"
	else
		_qwp="${USERPROFILE}"
	fi
	for _qwk in "${_qwp}/.ssh/id_ed25519" "${_qwp}/.ssh/id_ecdsa" "${_qwp}/.ssh/id_rsa"; do
		if [ -f "${_qwk}" ]; then
			_win_path "${_qwk}"
			return 0
		fi
	done
}

_qemu_ssh_id_opt() {
	_qsi_key="$(_qemu_ssh_key_path)"
	[ -n "${_qsi_key}" ] && printf '%s' "-i ${_qsi_key} -o IdentitiesOnly=yes" || true
}

_wait_qemu_ssh() {
	_w_user="$1"; _w_port="$2"; _w_max="${3:-64}"; _w=0
	_w_ssh="$(_qemu_ssh_bin)"
	_w_key="$(_qemu_ssh_key_path)"
	_w_null="/dev/null"
	case "${_w_ssh}" in *.exe|*.EXE) _w_null="NUL" ;; esac
	while [ "${_w}" -lt "${_w_max}" ]; do
		set -- -p "${_w_port}" -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=no -o "UserKnownHostsFile=${_w_null}" -o "GlobalKnownHostsFile=${_w_null}" -o LogLevel=ERROR
		[ -n "${_w_key}" ] && set -- "$@" -i "${_w_key}" -o IdentitiesOnly=yes
		if MSYS2_ARG_CONV_EXCL="*" "${_w_ssh}" "$@" "${_w_user}@127.0.0.1" true > "/dev/null" 2>&1; then return 0; fi
		_is_running || { _ui_err "QEMU '${_vm_name}' encerrou durante boot."; return 1; }
		[ "${_w}" -gt 0 ] && [ $((_w % 8)) -eq 0 ] && _ui_sub "Aguardando SSH QEMU '${_vm_name}' (127.0.0.1:${_w_port}) [$((_w * 2))s]..."
		sleep 2; _w=$((_w + 1))
	done
	return 1
}
