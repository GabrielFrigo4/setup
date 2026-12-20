#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: FreeBSD Virtual Terminal Dynamic Console Font Scaler
# ----------------------------------------------------------------
# PROVIDE: vt_autofont
# REQUIRE: kld syscons
# KEYWORD: nojail

set -eu
set +u 2> "/dev/null" || true

. /etc/rc.subr

name="vt_autofont"
rcvar="vt_autofont_enable"
start_cmd="vt_autofont_start"

vt_autofont_start() {
	_helper="/usr/local/libexec/vt-autofont.lua"
	[ -x "${_helper}" ] || _helper="$(cd "$(dirname "$0")" && pwd)/vt-autofont.lua"
	if [ -x "/usr/libexec/flua" ] && [ -f "${_helper}" ]; then
		/usr/libexec/flua "${_helper}" apply
		return 0
	fi
	_font="spleen-12x24"
	if [ -f "/usr/share/vt/fonts/${_font}.fnt" ]; then
		for _tty in /dev/ttyv*; do
			[ -c "${_tty}" ] && vidcontrol -f "/usr/share/vt/fonts/${_font}.fnt" < "${_tty}" > "/dev/null" 2>&1 || true
		done
	fi
}

load_rc_config "${name}"
: "${vt_autofont_enable:=YES}"
: "${_rc_svcj:=}"
run_rc_command "$1"
