#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: FreeBSD Interface Isolation, Failover & Self-Healing
# ----------------------------------------------------------------
set -eu

if [ -z "${_NET_SWITCH_LOCKED:-}" ] && command -v lockf > "/dev/null" 2>&1; then
	exec env _NET_SWITCH_LOCKED=1 lockf -s -t 10 "/var/run/net-auto-switch.lock" "$0" "$@"
fi

_act="${1:-auto}"
_pin_file="/var/run/net-switch.pin"
_wired_if="${NET_WIRED_IF:-re0}"
_usb_if="${NET_USB_IF:-ue0}"

_wired_up() { ifconfig "${_wired_if}" 2> "/dev/null" | grep -q "status: active"; }
_stop_rtsold() { service rtsold onestop > "/dev/null" 2>&1 || pkill -x rtsold > "/dev/null" 2>&1 || true; }
_flush_routes() { route -4 delete default > "/dev/null" 2>&1 || true; route -6 delete default > "/dev/null" 2>&1 || true; }

_pin_active() {
	[ -f "${_pin_file}" ] || return 1
	_pinned="$(sed -n '1p' "${_pin_file}" 2> "/dev/null" || true)"
	if [ -n "${_pinned}" ] && ifconfig "${_pinned}" > "/dev/null" 2>&1; then return 0; fi
	rm -f "${_pin_file}"
	return 1
}

_wifi_if() {
	if ifconfig wlan0 > "/dev/null" 2>&1; then echo "wlan0"
	elif ifconfig wifibox0 > "/dev/null" 2>&1; then echo "wifibox0"
	else return 1; fi
}

_strip_ip() {
	for _addr in $(ifconfig "$1" 2> "/dev/null" | awk '/^[[:space:]]*inet /{print $2}'); do
		ifconfig "$1" inet "${_addr}" delete > "/dev/null" 2>&1 || true
	done
}

_strip_iface() {
	_si="$1"; _keep="${2:-0}"
	ifconfig "${_si}" > "/dev/null" 2>&1 || return 0
	service dhclient stop "${_si}" > "/dev/null" 2>&1 || true
	case "${_si}" in wlan*) service wpa_supplicant onestop "${_si}" > "/dev/null" 2>&1 || true ;; esac
	resolvconf -f -d "${_si}" > "/dev/null" 2>&1 || true
	resolvconf -f -d "${_si}:slaac" > "/dev/null" 2>&1 || true
	_strip_ip "${_si}"
	ifconfig "${_si}" inet6 -accept_rtadv ifdisabled > "/dev/null" 2>&1 || true
	if [ "${_keep}" -eq 1 ]; then ifconfig "${_si}" up > "/dev/null" 2>&1 || true; else ifconfig "${_si}" down > "/dev/null" 2>&1 || true; fi
}

_wait_route() {
	_w=0; _max="${2:-8}"
	while [ "${_w}" -lt "${_max}" ]; do
		if ifconfig "$1" 2> "/dev/null" | grep -q "inet " && route -n get -inet default 2> "/dev/null" | grep -Eq "interface:[[:space:]]+$1([[:space:]]|$)"; then
			return 0
		fi
		sleep 1; _w=$((_w + 1))
	done
	return 1
}

_activate_dhcp() {
	resolvconf -f -d "$1" > "/dev/null" 2>&1 || true
	resolvconf -f -d "$1:slaac" > "/dev/null" 2>&1 || true
	case "$1" in
		wifibox*)
			if [ "${WIFIBOX_IPV6:-0}" = "1" ]; then
				ifconfig "$1" inet6 -ifdisabled accept_rtadv up > "/dev/null" 2>&1 || true
			else
				ifconfig "$1" inet6 -accept_rtadv ifdisabled up > "/dev/null" 2>&1 || true
			fi
			;;
		*) ifconfig "$1" inet6 -ifdisabled accept_rtadv up > "/dev/null" 2>&1 || true ;;
	esac
	service dhclient forcerestart "$1" > "/dev/null" 2>&1 || true
	_wait_route "$1" "${2:-8}" || return 1
	case "$1" in
		wifibox*) [ "${WIFIBOX_IPV6:-0}" = "1" ] && /usr/sbin/rtsold -i -F -m -p "/var/run/rtsold.pid" "$1" > "/dev/null" 2>&1 || true ;;
		*) /usr/sbin/rtsold -i -F -m -p "/var/run/rtsold.pid" "$1" > "/dev/null" 2>&1 || true ;;
	esac
	return 0
}

_switch_wired() {
	_stop_rtsold
	_strip_iface wifibox0 0; _strip_iface wlan0 0; _strip_iface "${_usb_if}" 1
	_flush_routes
	if ! _activate_dhcp "${_wired_if}" 10; then
		logger -t net-auto-switch "${_wired_if} sem DHCP/rota após 10s; rollback para Wi-Fi." 2> "/dev/null" || true
		_switch_wifi || true
		return 0
	fi
}

_switch_wifi() {
	_wi="$(_wifi_if)" || return 0
	_stop_rtsold
	_strip_iface "${_wired_if}" 1; _strip_iface "${_usb_if}" 1
	if [ "${_wi}" = "wlan0" ]; then _strip_iface wifibox0 0; else _strip_iface wlan0 0; fi
	_flush_routes
	if [ "${_wi}" = "wlan0" ]; then
		resolvconf -f -d wlan0 > "/dev/null" 2>&1 || true
		resolvconf -f -d wlan0:slaac > "/dev/null" 2>&1 || true
		ifconfig wlan0 inet6 -ifdisabled accept_rtadv up > "/dev/null" 2>&1 || true
		if ! pgrep -f "wpa_supplicant.*wlan0" > "/dev/null" 2>&1; then
			service wpa_supplicant onestart wlan0 > "/dev/null" 2>&1 || true
		elif wpa_cli -i wlan0 status 2> "/dev/null" | grep -q "wpa_state=INTERFACE_DISABLED"; then
			wpa_cli -i wlan0 reconnect > "/dev/null" 2>&1 || true
		fi
		_w=0
		while [ "${_w}" -lt 8 ]; do
			ifconfig wlan0 2> "/dev/null" | grep -q "status: associated" && break
			sleep 1; _w=$((_w + 1))
		done
		if ifconfig wlan0 2> "/dev/null" | grep -q "status: associated"; then
			service dhclient forcerestart wlan0 > "/dev/null" 2>&1 || true
			_wait_route wlan0 8 || true
		else
			service dhclient stop wlan0 > "/dev/null" 2>&1 || true
		fi
		/usr/sbin/rtsold -i -F -m -p "/var/run/rtsold.pid" wlan0 > "/dev/null" 2>&1 || true
	else
		_activate_dhcp "${_wi}" 8 || true
	fi
}

_switch_usb() {
	ifconfig "${_usb_if}" > "/dev/null" 2>&1 || return 0
	_stop_rtsold
	_strip_iface "${_wired_if}" 1; _strip_iface wifibox0 0; _strip_iface wlan0 0
	_flush_routes
	_activate_dhcp "${_usb_if}" 8 || true
}

_auto_cascade() {
	if _wired_up; then _switch_wired
	elif _wifi_if > "/dev/null"; then _switch_wifi
	elif ifconfig "${_usb_if}" > "/dev/null" 2>&1; then _switch_usb
	fi
}

_probe_ext() {
	ping -c 1 -t 2 1.1.1.1 > "/dev/null" 2>&1 && return 0
	ping -c 1 -t 2 9.9.9.9 > "/dev/null" 2>&1 && return 0
	return 1
}

_heal_net() {
	_probe_ext && return 0
	_def_if="$(route -n get -inet default 2> "/dev/null" | awk '/interface:/{print $2; exit}' || true)"
	if [ -z "${_def_if}" ] && _pin_active; then _def_if="${_pinned}"; fi
	logger -t net-auto-switch "Auto-cura acionada (iface=${_def_if:-nenhuma})." 2> "/dev/null" || true
	case "${_def_if}" in
		wifibox*|wlan*|"")
			if [ -S "/var/run/wpa_supplicant/wlan0" ] && command -v wpa_cli > "/dev/null" 2>&1; then
				timeout 3 wpa_cli -i wlan0 reassociate > "/dev/null" 2>&1 || true
				sleep 2
			fi
			if [ -n "${_def_if}" ]; then
				_activate_dhcp "${_def_if}" 6 || true
			elif _pin_active; then
				case "${_pinned}" in wifibox*|wlan*) _switch_wifi ;; "${_usb_if}") _switch_usb ;; *) _switch_wired ;; esac
			else
				_auto_cascade
			fi
			sleep 2
			_probe_ext && return 0
			if [ "${_def_if:-}" = "wifibox0" ] || { [ -z "${_def_if}" ] && [ -x "/usr/local/etc/rc.d/wifibox" ]; }; then
				logger -t net-auto-switch "Estágio 2: reiniciando serviço wifibox..." 2> "/dev/null" || true
				service wifibox restart > "/dev/null" 2>&1 || true
				_w=0
				while [ "${_w}" -lt 8 ]; do
					ifconfig wifibox0 > "/dev/null" 2>&1 && break
					sleep 1; _w=$((_w + 1))
				done
				if _pin_active; then _switch_wifi; else _auto_cascade; fi
			fi
			;;
	esac
}

case "${_act}" in
	wired) _pin_active && exit 0; sleep 2; _wired_up || exit 0; _switch_wired ;;
	wifi) _pin_active && exit 0; sleep 2; _wired_up && exit 0; _auto_cascade ;;
	usb) _switch_usb ;;
	usb-detach)
		if [ -f "${_pin_file}" ]; then
			case "$(sed -n '1p' "${_pin_file}" 2> "/dev/null" || true)" in ue*) rm -f "${_pin_file}" ;; esac
		fi
		_pin_active || _auto_cascade
		;;
	heal) _heal_net ;;
	auto|*) rm -f "${_pin_file}"; _auto_cascade ;;
esac
