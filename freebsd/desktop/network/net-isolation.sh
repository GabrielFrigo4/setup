#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: FreeBSD Network Isolation, Failover & Watchdog
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando isolamento, failover e watchdog de rede..."

WIRED_IF="${1:-re0}"
USB_IF="${2:-ue0}"

${ELEVATE} install -m 0755 "${_setup_root}/freebsd/desktop/network/net-auto-switch.lua" "/usr/local/sbin/net-auto-switch"

cat <<- "EOF" | ${ELEVATE} tee "/usr/local/sbin/net-watchdog" > "/dev/null"
	#!/usr/bin/env sh
	set -eu
	_fails=0; _last_heal=0
	_probe() {
		ping -c 1 -t 2 1.1.1.1 > "/dev/null" 2>&1 && return 0
		ping -c 1 -t 2 9.9.9.9 > "/dev/null" 2>&1 && return 0
		return 1
	}
	while :; do
		sleep 20
		_def_if="$(route -n get -inet default 2> "/dev/null" | awk '/interface:/{print $2; exit}' || true)"
		case "${_def_if}" in
			wifibox*|wlan*|"")
				if _probe; then
					_fails=0
				else
					_fails=$((_fails + 1))
					_now="$(date +%s 2> "/dev/null" || echo 0)"
					if [ "${_fails}" -ge 3 ] && [ $((_now - _last_heal)) -ge 60 ]; then
						_last_heal="${_now}"; _fails=0
						/usr/local/sbin/net-auto-switch heal > "/dev/null" 2>&1 || true
					fi
				fi
				;;
			*) _fails=0 ;;
		esac
	done
EOF
${ELEVATE} chmod 0755 "/usr/local/sbin/net-watchdog"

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

cat <<- "EOF" | ${ELEVATE} tee "/usr/local/etc/rc.d/net_watchdog" > "/dev/null"
	#!/usr/bin/env sh
	# PROVIDE: net_watchdog
	# REQUIRE: net_isolation
	# KEYWORD: nojail shutdown
	. /etc/rc.subr
	name="net_watchdog"; rcvar="net_watchdog_enable"
	pidfile="/var/run/net-watchdog.pid"
	command="/usr/sbin/daemon"
	command_args="-f -p ${pidfile} /usr/local/sbin/net-watchdog"
	load_rc_config "${name}"; : "${net_watchdog_enable:=YES}"; : "${_rc_svcj:=}"; run_rc_command "$1"
EOF
${ELEVATE} chmod 0755 "/usr/local/etc/rc.d/net_watchdog"

${ELEVATE} mkdir -p "/usr/local/etc/devd"
cat <<- "EOF" | ${ELEVATE} tee "/usr/local/etc/devd/ethernet-wifi-isolation.conf" > "/dev/null"
	notify 100 { match "system" "IFNET"; match "subsystem" "re[0-9]+"; match "type" "LINK_UP"; action "/usr/local/sbin/net-auto-switch wired &"; };
	notify 100 { match "system" "IFNET"; match "subsystem" "re[0-9]+"; match "type" "LINK_DOWN"; action "/usr/local/sbin/net-auto-switch wifi &"; };
	notify 100 { match "system" "IFNET"; match "subsystem" "ue[0-9]+"; match "type" "DETACH"; action "/usr/local/sbin/net-auto-switch usb-detach &"; };
EOF
${ELEVATE} chmod 0644 "/usr/local/etc/devd/ethernet-wifi-isolation.conf"

for _sr in "ifconfig_${WIRED_IF}=up" "ifconfig_${WIRED_IF}_ipv6=inet6 auto_linklocal" "ifconfig_${USB_IF}=up" \
	"rtsold_enable=NO" "background_dhclient=YES" "net_isolation_enable=YES" "net_watchdog_enable=YES"; do
	${ELEVATE} sysrc "${_sr}" > "/dev/null" 2>&1 || true
done
if [ "$(sysrc -qn wifibox_enable 2> "/dev/null" || true)" = "YES" ]; then
	${ELEVATE} sysrc ifconfig_wifibox0="up" > "/dev/null" 2>&1 || true
fi

_ui_ok "Isolamento e watchdog de rede configurados!"
