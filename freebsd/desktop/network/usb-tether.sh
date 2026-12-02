#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: USB Tethering (RNDIS/CDC/iPhone)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

IFACE="${1:-ue0}"

_ui_step "Configurando tethering USB (${IFACE})..."

for _sr in "ifconfig_${IFACE}=DHCP" "ifconfig_${IFACE}_ipv6=inet6 auto_linklocal" "background_dhclient=YES"; do
	_k="${_sr%%=*}"
	_v="${_sr#*=}"
	[ "$(sysrc -n "${_k}" 2> "/dev/null" || true)" != "${_v}" ] && ${ELEVATE} sysrc "${_sr}" > "/dev/null" 2>&1 || true
done

_ui_ok "Tethering USB configurado para '${IFACE}'!"
