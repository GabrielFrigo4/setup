#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: NetBSD Kernel Sysctl Tunables
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Aplicando tunables de kernel NetBSD em /etc/sysctl.conf..."

_ensure_sysctl() {
	_key="$1"
	_val="$2"
	${ELEVATE} sysctl -w "${_key}=${_val}" > "/dev/null" 2>&1 || true
	if [ -f "/etc/sysctl.conf" ] && grep -q "^${_key}=" "/etc/sysctl.conf" 2> "/dev/null"; then
		_tmp="$(mktemp "/tmp/sysctl.conf.XXXXXX")"
		awk -v k="${_key}" -v v="${_val}" 'BEGIN{FS=OFS="="} $1==k{$0=k"="v} {print}' "/etc/sysctl.conf" > "${_tmp}"
		${ELEVATE} cp "${_tmp}" "/etc/sysctl.conf"
		${ELEVATE} chmod 0644 "/etc/sysctl.conf"
		rm -f "${_tmp}"
	else
		printf '%s=%s\n' "${_key}" "${_val}" | ${ELEVATE} tee -a "/etc/sysctl.conf" > "/dev/null"
	fi
}

_ensure_sysctl "kern.maxfiles" "32768"
_ensure_sysctl "kern.maxvnodes" "131072"

_ui_ok "Tunables NetBSD configurados com sucesso!"
