#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Wifibox Driver Guest
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

PASSTHRU_PCI="${1:-}"
BLOCK_MOD="${2:-}"
SUBNET_PREFIX="${WIFIBOX_SUBNET:-10.254.0}"
_wb_dir="/usr/local/etc/wifibox"

_ui_step "Configurando subsistema Wifibox (${SUBNET_PREFIX}.0/24)..."

(pkg info -e wifibox && pkg info -e wifibox-alpine) > "/dev/null" 2>&1 || ${ELEVATE} pkg install -y net/wifibox net/wifibox-alpine

if [ -z "${PASSTHRU_PCI}" ]; then
	PASSTHRU_PCI="$(pciconf -l 2> "/dev/null" | sed -n 's/.*@pci[0-9]*:\([0-9]*:[0-9]*:[0-9]*\):.*class=0x0280.*/\1/p' | head -n 1 | tr ':' '/')"
fi
if [ -z "${BLOCK_MOD}" ]; then
	_wlan_dev="$(sysctl -n net.wlan.devices 2> "/dev/null" | awk '{print $1}')"
	[ -n "${_wlan_dev}" ] && BLOCK_MOD="if_${_wlan_dev%%[0-9]*}"
fi

for _rel in bhyve.conf core.conf appliance/interfaces.conf appliance/udhcpd.conf appliance/uds_passthru.conf; do
	if [ ! -f "${_wb_dir}/${_rel}" ] && [ -f "${_wb_dir}/${_rel}.sample" ]; then
		${ELEVATE} cp "${_wb_dir}/${_rel}.sample" "${_wb_dir}/${_rel}"
	fi
done

_wb_patch() {
	_tgt="$1"; _expr="$2"; _mode="$3"
	[ -f "${_tgt}" ] || return 0
	_tmp="$(mktemp "/tmp/wifibox_cfg.XXXXXX")"
	sed -E "${_expr}" "${_tgt}" > "${_tmp}"
	if ! cmp -s "${_tmp}" "${_tgt}" 2> "/dev/null"; then
		${ELEVATE} cp "${_tmp}" "${_tgt}"
		${ELEVATE} chmod "${_mode}" "${_tgt}"
	fi
	rm -f "${_tmp}"
}

[ -n "${PASSTHRU_PCI}" ] && _wb_patch "${_wb_dir}/bhyve.conf" "s#^passthru=.*#passthru=${PASSTHRU_PCI}#" "0644"
_wb_patch "${_wb_dir}/appliance/interfaces.conf" 's#(^[[:space:]]*address[[:space:]]+)([0-9]+\.[0-9]+\.[0-9]+)\.([0-9]+)#\1'"${SUBNET_PREFIX}"'.\3#' "0640"
_wb_patch "${_wb_dir}/appliance/udhcpd.conf" 's|(^[[:space:]]*(start|end|opt[[:space:]]+router)[[:space:]]+)([0-9]+\.[0-9]+\.[0-9]+)\.([0-9]+)|\1'"${SUBNET_PREFIX}"'.\4|; s|^[[:space:]]*opt[[:space:]]+dns[[:space:]].*|opt dns 1.1.1.1 9.9.9.9 %%DNS%%|; s|^[[:space:]]*opt[[:space:]]+domain[[:space:]]+%%DOMAIN%%|#opt domain %%DOMAIN%%|; s|^[[:space:]]*opt[[:space:]]+lease[[:space:]].*|opt lease 600|' "0640"
_wb_patch "${_wb_dir}/appliance/uds_passthru.conf" 's#(^network=)([0-9]+\.[0-9]+\.[0-9]+)\.([0-9]+)#\1'"${SUBNET_PREFIX}"'.\3#' "0640"

_wb_wpa="${_wb_dir}/wpa_supplicant/wpa_supplicant.conf"
if [ ! -f "${_wb_wpa}" ]; then
	${ELEVATE} mkdir -p "${_wb_dir}/wpa_supplicant"
	if [ -f "/etc/wpa_supplicant.conf" ]; then
		${ELEVATE} cp "/etc/wpa_supplicant.conf" "${_wb_wpa}"
	else
		cat <<- "EOF" | ${ELEVATE} tee "${_wb_wpa}" > "/dev/null"
			ctrl_interface=/var/run/wpa_supplicant
			ctrl_interface_group=wheel
			update_config=1
		EOF
	fi
	${ELEVATE} chmod 0600 "${_wb_wpa}"
fi

_sysrc_add_tok() {
	_sk="$1"; _sv="$2"
	case " $(sysrc -qn "${_sk}" 2> "/dev/null" || true) " in *" ${_sv} "*) ;; *) ${ELEVATE} sysrc "${_sk}+=${_sv}" > "/dev/null" 2>&1 || true ;; esac
}

_sysrc_add_tok kld_list vmm
_sysrc_add_tok kld_list nmdm
[ -n "${BLOCK_MOD}" ] && _sysrc_add_tok devmatch_blocklist "${BLOCK_MOD}"
_wb_if_mode="DHCP"
[ "$(sysrc -qn net_isolation_enable 2> "/dev/null" || true)" = "YES" ] && _wb_if_mode="up"
${ELEVATE} sysrc wifibox_enable="YES" devmatch_enable="YES" ifconfig_wifibox0="${_wb_if_mode}" \
	ifconfig_wifibox0_ipv6="inet6 auto_linklocal" background_dhclient="YES" > "/dev/null" 2>&1

_ui_ok "Wifibox configurado (${PASSTHRU_PCI:-sem-pci}, ${SUBNET_PREFIX}.0/24)!"
