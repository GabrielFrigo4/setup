#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Dell Vostro 3520 FreeBSD Hardware Quirks (Opt-In)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/bsd.sh"

_ui_step "Aplicando ajustes de hardware para Dell Vostro 3520 (FreeBSD)..."

### --------------------------------
### INTEL ALDER LAKE DRM
### --------------------------------
_fb_ver="$(freebsd-version -u 2> "/dev/null" || uname -r)"; _fb_num="${_fb_ver%%-*}"
_fb_maj="${_fb_num%%.*}"; _fb_maj="${_fb_maj%%[!0-9]*}"; _fb_min="${_fb_num#*.}"; _fb_min="${_fb_min%%[!0-9]*}"

if [ "${_fb_maj:-15}" -lt 15 ] || { [ "${_fb_maj:-15}" -eq 15 ] && [ "${_fb_min:-0}" -lt 2 ]; }; then
	if ! pkg info -e drm-66-kmod > "/dev/null" 2>&1; then
		${ELEVATE} pkg delete -f -y drm-kmod drm-612-kmod > "/dev/null" 2>&1 || true
		${ELEVATE} pkg install --yes graphics/drm-66-kmod graphics/gpu-firmware-intel-kmod-alderlake \
			multimedia/libva-intel-media-driver multimedia/libva-utils 2> "/dev/null" || true
	fi
	pkg lock -l 2> "/dev/null" | grep -q "drm-66-kmod" || ${ELEVATE} pkg lock -y drm-66-kmod > "/dev/null" 2>&1 || true
else
	pkg lock -l 2> "/dev/null" | grep -q "drm-66-kmod" && ${ELEVATE} pkg unlock -y drm-66-kmod > "/dev/null" 2>&1 || true
	${ELEVATE} pkg install --yes graphics/drm-kmod graphics/gpu-firmware-intel-kmod-alderlake \
		multimedia/libva-intel-media-driver multimedia/libva-utils 2> "/dev/null" || true
fi

case " $(sysrc -n kld_list 2> "/dev/null" || true) " in *"/boot/modules/i915kms.ko"*) ${ELEVATE} sysrc kld_list-="/boot/modules/i915kms.ko" > "/dev/null" 2>&1 || true ;; esac
case " $(sysrc -n kld_list 2> "/dev/null" || true) " in *" i915kms "*) ;; *) ${ELEVATE} sysrc kld_list+="i915kms" > "/dev/null" 2>&1 || true ;; esac

### --------------------------------
### LOADER TUNABLES
### --------------------------------
if [ -f "/boot/loader.conf" ]; then
	for _e in "compat.linuxkpi.i915_enable_psr=0" "compat.linuxkpi.i915_enable_psr2_sel_fetch=0" \
		"compat.linuxkpi.i915_enable_fbc=0" "compat.linuxkpi.i915_enable_dc=0" \
		"compat.linuxkpi.i915_enable_guc=2" "compat.linuxkpi.i915_disable_power_well=0" \
		"kern.ipc.shmseg=1024" "kern.ipc.shmmni=1024" "kern.maxproc=100000" \
		"compat.linuxkpi.skb.mem_limit=1" "compat.linuxkpi.rtw88_disable_lps_deep=1" \
		"compat.linuxkpi.rtw88_pci_disable_aspm=1" "hw.pci.enable_aspm=0" \
		"if_re_load=YES" "if_re_name=/boot/modules/if_re.ko" "uplcom_load=YES" "ng_ubt_load=YES"; do
		_set_kv "/boot/loader.conf" "${_e%%=*}" "${_e#*=}" '"'
	done
fi

### --------------------------------
### REALTEK NIC AND WI-FI BACKEND
### --------------------------------
WIFI_BACKEND="${VOSTRO_WIFI_BACKEND:-wifibox}"
pkg info -e realtek-re-kmod > "/dev/null" 2>&1 || ${ELEVATE} pkg install --yes net/realtek-re-kmod 2> "/dev/null" || true
pkg info -x "^wifi-firmware-rtw88-kmod" > "/dev/null" 2>&1 || ${ELEVATE} pkg install --yes wifi-firmware-rtw88-kmod-rtw8821c 2> "/dev/null" || true
for _sr in "ifconfig_re0=DHCP" "ifconfig_re0_ipv6=inet6 auto_linklocal" "rtsold_enable=NO" "background_dhclient=YES" "net_isolation_enable=YES"; do
	${ELEVATE} sysrc "${_sr}" > "/dev/null" 2>&1 || true
done
sh "${_setup_root}/freebsd/desktop/network/usb-tether.sh" "ue0"
${ELEVATE} sysrc -x rtsold_flags wpa_supplicant_enable > "/dev/null" 2>&1 || true

if [ "${WIFI_BACKEND}" = "native" ]; then
	${ELEVATE} sysrc wifibox_enable="NO" > "/dev/null" 2>&1 || true
	${ELEVATE} sysrc devmatch_blocklist-="if_rtw88" > "/dev/null" 2>&1 || true
	${ELEVATE} sysrc -x ifconfig_wifibox0 ifconfig_wifibox0_ipv6 > "/dev/null" 2>&1 || true
	for _sr in "wlans_rtw880=wlan0" "create_args_wlan0=country BR regdomain FCC" "ifconfig_wlan0=up WPA DHCP -bgscan" "ifconfig_wlan0_ipv6=inet6 auto_linklocal"; do
		${ELEVATE} sysrc "${_sr}" > "/dev/null" 2>&1 || true
	done
	if [ ! -f "/etc/wpa_supplicant.conf" ]; then
		cat <<- "EOF" | ${ELEVATE} tee "/etc/wpa_supplicant.conf" > "/dev/null"
			ctrl_interface=/var/run/wpa_supplicant
			ctrl_interface_group=wheel
			update_config=1
		EOF
		${ELEVATE} chmod 0600 "/etc/wpa_supplicant.conf"
	fi
else
	sh "${_setup_root}/freebsd/desktop/network/wifibox.sh" "3/0/0" "if_rtw88"
	${ELEVATE} sysrc -x wlans_rtw880 create_args_wlan0 ifconfig_wlan0 ifconfig_wlan0_ipv6 > "/dev/null" 2>&1 || true
fi

cat <<- "EOF" | ${ELEVATE} tee "/usr/local/sbin/net-auto-switch" > "/dev/null"
	#!/usr/bin/env sh
	set -eu
	if [ -z "${_NET_SWITCH_LOCKED:-}" ] && command -v lockf > "/dev/null" 2>&1; then
		exec env _NET_SWITCH_LOCKED=1 lockf -s -t 10 "/var/run/net-auto-switch.lock" "$0" "$@"
	fi
	_act="${1:-auto}"
	_pin_file="/var/run/net-switch.pin"
	_wired_up() { ifconfig re0 2> "/dev/null" | grep -q "status: active"; }
	_stop_rtsold() { service rtsold onestop > "/dev/null" 2>&1 || pkill -x rtsold > "/dev/null" 2>&1 || true; }
	_flush_routes() { route -4 delete default > "/dev/null" 2>&1 || true; route -6 delete default > "/dev/null" 2>&1 || true; }
	_pin_active() {
		[ -f "${_pin_file}" ] || return 1
		_pinned="$(sed -n '1p' "${_pin_file}" 2> "/dev/null" || true)"
		if [ -n "${_pinned}" ] && ifconfig "${_pinned}" > "/dev/null" 2>&1; then
			return 0
		fi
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
		_w=0
		while [ "${_w}" -lt 5 ]; do
			route -n get -inet default 2> "/dev/null" | grep -Eq "interface:[[:space:]]+$1([[:space:]]|$)" && return 0
			sleep 1; _w=$((_w + 1))
		done
		return 0
	}
	_activate_dhcp() {
		resolvconf -f -d "$1" > "/dev/null" 2>&1 || true
		resolvconf -f -d "$1:slaac" > "/dev/null" 2>&1 || true
		ifconfig "$1" inet6 -ifdisabled accept_rtadv up > "/dev/null" 2>&1 || true
		service dhclient forcerestart "$1" > "/dev/null" 2>&1 || true
		_wait_route "$1"
		/usr/sbin/rtsold -i -F -m -p "/var/run/rtsold.pid" "$1" > "/dev/null" 2>&1 || true
	}
	_switch_wired() {
		_stop_rtsold
		_strip_iface wifibox0 0; _strip_iface wlan0 0; _strip_iface ue0 1
		_flush_routes
		_activate_dhcp re0
	}
	_switch_wifi() {
		_wired_up && return 0
		_wi="$(_wifi_if)" || return 0
		_stop_rtsold
		_strip_iface re0 1; _strip_iface ue0 1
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
				_wait_route wlan0
			else
				service dhclient stop wlan0 > "/dev/null" 2>&1 || true
			fi
			/usr/sbin/rtsold -i -F -m -p "/var/run/rtsold.pid" wlan0 > "/dev/null" 2>&1 || true
		else
			_activate_dhcp "${_wi}"
		fi
	}
	_switch_usb() {
		ifconfig ue0 > "/dev/null" 2>&1 || return 0
		_stop_rtsold
		_strip_iface re0 1; _strip_iface wifibox0 0; _strip_iface wlan0 0
		_flush_routes
		_activate_dhcp ue0
	}
	_auto_cascade() {
		if _wired_up; then _switch_wired
		elif _wifi_if > "/dev/null"; then _switch_wifi
		elif ifconfig ue0 > "/dev/null" 2>&1; then _switch_usb
		fi
	}
	case "${_act}" in
		wired) _pin_active && exit 0; _switch_wired ;;
		wifi) _pin_active && exit 0; sleep 2; _wired_up && exit 0; _auto_cascade ;;
		usb) _switch_usb ;;
		usb-detach)
			if [ -f "${_pin_file}" ]; then
				case "$(sed -n '1p' "${_pin_file}" 2> "/dev/null" || true)" in ue*) rm -f "${_pin_file}" ;; esac
			fi
			_pin_active || _auto_cascade
			;;
		auto|*) rm -f "${_pin_file}"; _auto_cascade ;;
	esac
EOF
${ELEVATE} chmod 0755 "/usr/local/sbin/net-auto-switch"

cat <<- "EOF" | ${ELEVATE} tee "/usr/local/etc/rc.d/net_isolation" > "/dev/null"
	#!/usr/bin/env sh
	# PROVIDE: net_isolation
	# REQUIRE: NETWORKING
	# BEFORE: DAEMON
	# KEYWORD: nojail
	. /etc/rc.subr
	name="net_isolation"; rcvar="net_isolation_enable"
	start_cmd="[ -x /usr/local/sbin/net-auto-switch ] && /usr/local/sbin/net-auto-switch auto"
	load_rc_config "${name}"; : "${net_isolation_enable:=YES}"; : "${_rc_svcj:=}"; run_rc_command "$1"
EOF
${ELEVATE} chmod 0755 "/usr/local/etc/rc.d/net_isolation"

${ELEVATE} mkdir -p "/usr/local/etc/devd"
cat <<- "EOF" | ${ELEVATE} tee "/usr/local/etc/devd/ethernet-wifi-isolation.conf" > "/dev/null"
	notify 100 { match "system" "IFNET"; match "subsystem" "re[0-9]+"; match "type" "LINK_UP"; action "/usr/local/sbin/net-auto-switch wired &"; };
	notify 100 { match "system" "IFNET"; match "subsystem" "re[0-9]+"; match "type" "LINK_DOWN"; action "/usr/local/sbin/net-auto-switch wifi &"; };
	notify 100 { match "system" "IFNET"; match "subsystem" "ue[0-9]+"; match "type" "DETACH"; action "/usr/local/sbin/net-auto-switch usb-detach &"; };
EOF
${ELEVATE} chmod 0644 "/usr/local/etc/devd/ethernet-wifi-isolation.conf"

### --------------------------------
### AUDIO AND ACPI QUIRKS
### --------------------------------
for _sc in "hw.snd.default_unit=1" "hw.acpi.lid_switch_state=S5"; do
	${ELEVATE} sysctl "${_sc}" > "/dev/null" 2>&1 || true
	_set_kv "/etc/sysctl.conf" "${_sc%%=*}" "${_sc#*=}" ""
done
sysctl dev.pcm.2 > "/dev/null" 2>&1 && ${ELEVATE} sysctl dev.pcm.2.mixer.vol_0_0.val=0 dev.pcm.2.mixer.vol_0_1.val=0 > "/dev/null" 2>&1 || true
sysrc -q virtual_oss_default_control_device 2> "/dev/null" || ${ELEVATE} sysrc virtual_oss_default_control_device="" > "/dev/null" 2>&1 || true
for _df in /etc/devd/*.conf /usr/local/etc/devd/*.conf; do
	[ -f "${_df}" ] && grep -Eq "virtual_oss_cmd|virtual_oss_default_control_device" "${_df}" 2> "/dev/null" || continue
	_bak="$(mktemp "/tmp/devd.conf.XXXXXX")"; cp "${_df}" "${_bak}"
	${ELEVATE} sed -i '' -e ':a' -e '/\\$/N; s/\\\n[[:space:]]*/ /; ta' -E \
		-e 's|ctl=\$\(sysrc[[:space:]]+-qn[[:space:]]+virtual_oss_default_control_device[^;]*;[[:space:]]*\[[[:space:]]*-n[[:space:]]+\\?"\$\{ctl\}\\?"[[:space:]]*\][[:space:]]*&&[[:space:]]*\[[[:space:]]*-e[[:space:]]+\\?"/dev/\$\{ctl\}\\?"[[:space:]]*\][[:space:]]*&&[[:space:]]*(/usr/sbin/)?virtual_oss_cmd[[:space:]]+/dev/\$\{ctl\}|ctl=$(sysrc -qn virtual_oss_default_control_device 2>'\''/dev/null'\''); [ -c /dev/${ctl:-nonexistent} ] \&\& /usr/sbin/virtual_oss_cmd /dev/${ctl}|g' \
		-e 's|(/usr/sbin/)?virtual_oss_cmd[[:space:]]+/dev/\$\(sysrc[[:space:]]+(-[a-zA-Z]*n[a-zA-Z]*[[:space:]]+)?virtual_oss_default_control_device\)|ctl=$(sysrc -qn virtual_oss_default_control_device 2>'\''/dev/null'\''); [ -c /dev/${ctl:-nonexistent} ] \&\& /usr/sbin/virtual_oss_cmd /dev/${ctl}|g' "${_df}" 2> "/dev/null" || true
	command -v devd > "/dev/null" 2>&1 && command -v timeout > "/dev/null" 2>&1 && { _st=0; ${ELEVATE} timeout 1 devd -d -f "${_df}" > "/dev/null" 2>&1 || _st=$?; [ "${_st}" -ne 0 ] && [ "${_st}" -ne 124 ] && ${ELEVATE} cp "${_bak}" "${_df}"; }
	rm -f "${_bak}"
done

_ui_ok "Quirks de hardware Dell Vostro 3520 aplicados com sucesso!"
