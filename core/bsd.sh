#!/usr/bin/env sh
# ----------------------------------------------------------------
# Core: FreeBSD Configuration Key-Value & ZFS Pool Helpers
# ----------------------------------------------------------------
set -eu

_set_kv() {
	_f="$1"
	_k="$2"
	_v="$3"
	_q="${4:-}"
	if grep -q "^[[:space:]]*${_k}=" "${_f}" 2> "/dev/null"; then
		_tmp="$(mktemp "/tmp/setup_kv.XXXXXX")"
		sed "s|^[[:space:]]*${_k}=.*|${_k}=${_q}${_v}${_q}|" "${_f}" > "${_tmp}"
		${ELEVATE} cp "${_tmp}" "${_f}"
		${ELEVATE} chmod 0644 "${_f}"
		rm -f "${_tmp}"
	else
		echo "${_k}=${_q}${_v}${_q}" | ${ELEVATE} tee -a "${_f}" > "/dev/null"
	fi
}

_detect_zfs_pool() {
	_pool="$(mount 2> "/dev/null" | awk '$3 == "/" && $4 ~ /zfs/ { sub(/\/.*/, "", $1); print $1; exit }' || true)"
	if [ -z "${_pool}" ] && command -v zpool > "/dev/null" 2>&1; then
		_pool="$(zpool list -H -o name 2> "/dev/null" | head -n 1 || true)"
	fi
	printf '%s\n' "${_pool}"
}
