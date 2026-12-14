#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: Android Runtime (Waydroid / Emulator / x86)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"

_vm_require_bare_metal "android" || exit 1

_action="${1:-}"
_vm_name="${2:-${ANDROID_VM_NAME:-Android}}"
[ "$#" -ge 2 ] && shift 2 || { [ "$#" -ge 1 ] && shift 1 || { _ui_err "Uso: backend-android.sh <create|start|stop|restart|status|console|ip|adb|destroy> <nome> [args...]"; exit 1; }; }

_engine=""
_vm_gui="${VM_GUI:-0}"
_iso_path=""
_ram="${VM_RAM:-4G}"
_cpus="${VM_CPUS:-4}"
_disk="${VM_DISK:-32G}"
_dry_run=0
_force=0
_adb_args=""

while [ "$#" -gt 0 ]; do
	case "$1" in
		--engine)   [ "$#" -ge 2 ] || exit 1; _engine="$2"; shift 2 ;;
		--engine=*) _engine="${1#*=}"; shift ;;
		--gui|-g)   _vm_gui=1; shift ;;
		--cli)      _vm_gui=0; shift ;;
		--iso)      [ "$#" -ge 2 ] || exit 1; _iso_path="$2"; shift 2 ;;
		--iso=*)    _iso_path="${1#*=}"; shift ;;
		--ram)      [ "$#" -ge 2 ] || exit 1; _ram="$2"; shift 2 ;;
		--ram=*)    _ram="${1#*=}"; shift ;;
		--cpus)     [ "$#" -ge 2 ] || exit 1; _cpus="$2"; shift 2 ;;
		--cpus=*)   _cpus="${1#*=}"; shift ;;
		--disk)     [ "$#" -ge 2 ] || exit 1; _disk="$2"; shift 2 ;;
		--disk=*)   _disk="${1#*=}"; shift ;;
		-n|--dry-run) _dry_run=1; shift ;;
		-f|--force)   _force=1; shift ;;
		*)            _adb_args="${_adb_args:+${_adb_args} }$1"; shift ;;
	esac
done

case "${DETECTED_OS}" in
	linux)   _allowed="waydroid|emulator|x86"; _def_engine="waydroid" ;;
	windows) _allowed="emulator|x86";          _def_engine="emulator" ;;
	macos)   _allowed="emulator|x86";          _def_engine="emulator" ;;
	freebsd|openbsd|netbsd|illumos) _allowed="x86"; _def_engine="x86" ;;
	*) _ui_err "Android (ad) não suportado em '${DETECTED_OS}'."; exit 1 ;;
esac

_state_file="${XDG_STATE_HOME:-${HOME}/.local/state}/setup/android-${_vm_name}.env"
if [ -z "${_engine}" ] && [ -r "${_state_file}" ]; then
	# shellcheck disable=SC1090
	. "${_state_file}"
	_engine="${AD_ENGINE:-}"
fi
[ -n "${_engine}" ] || _engine="${_def_engine}"

case "|${_allowed}|" in
	*"|${_engine}|"*) ;;
	*) _ui_err "Engine '${_engine}' indisponível em '${DETECTED_OS}' (permitidas: ${_allowed})."; exit 1 ;;
esac

if [ "${_vm_gui}" -eq 1 ] && [ "${DETECTED_OS}" = "openbsd" ]; then
	_ui_err "OpenBSD vmm(4)/vmd(8) não suporta framebuffer gráfico (--gui); use modo --cli (serial)."
	exit 1
fi

export VM_GUI="${_vm_gui}"
_mode_lbl="cli"; [ "${_vm_gui}" -eq 1 ] && _mode_lbl="gui"

_save_ad_state() {
	mkdir -p "$(dirname "${_state_file}")"
	printf 'AD_ENGINE="%s"\nAD_IP="%s"\n' "${_engine}" "${1:-127.0.0.1}" >| "${_state_file}"
}

_resolve_sdk() {
	for _d in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "${HOME}/Android/Sdk" "${HOME}/Library/Android/sdk" "${LOCALAPPDATA:-}/Android/Sdk"; do
		[ -n "${_d}" ] && [ -d "${_d}" ] && { printf '%s\n' "${_d}"; return 0; }
	done
	return 1
}

_resolve_android_x86_iso() {
	if [ -n "${_iso_path}" ]; then
		[ -r "${_iso_path}" ] || { _ui_err "ISO Android não encontrada: '${_iso_path}'."; return 1; }
		printf '%s\n' "${_iso_path}"; return 0
	fi
	_cdir="$(_vm_image_cache_dir)"
	_ipath="${_cdir}/android-x86.iso"
	[ -f "${_ipath}" ] && { printf '%s\n' "${_ipath}"; return 0; }
	_url="${ANDROID_ISO_URL:-}"
	if [ -z "${_url}" ]; then
		_url="$(curl -fsSL --http2 --connect-timeout 10 "https://api.github.com/repos/BlissRoms-x86/BlissOS-x86/releases/latest" 2> "/dev/null" | grep -oE 'https://[^"]+\.iso' | head -n 1 || true)"
	fi
	[ -n "${_url}" ] || { _ui_err "Informe --iso <caminho.iso> ou defina ANDROID_ISO_URL para Android-x86/Bliss OS."; return 1; }
	mkdir -p "${_cdir}"
	_ui_step "Baixando ISO oficial Android-x86/Bliss OS..." >&2
	curl -fL --http2 --connect-timeout 15 --retry 3 --retry-delay 2 -C - -o "${_ipath}.part" "${_url}"
	mv -f "${_ipath}.part" "${_ipath}"
	printf '%s\n' "${_ipath}"
}

case "${_action}" in
	create)
		if [ "${_dry_run}" -eq 1 ]; then
			_ui_ok "Dry-run android (ad -> ${_vm_name}, host=${DETECTED_OS}, engine=${_engine}, mode=${_mode_lbl}, ram=${_ram}, cpus=${_cpus}, disk=${_disk})."
			exit 0
		fi
		case "${_engine}" in
			waydroid)
				command -v waydroid > "/dev/null" 2>&1 || { _ui_err "Waydroid não encontrado. Instale 'waydroid' no Linux host."; exit 1; }
				[ -d "/var/lib/waydroid/images" ] || ${ELEVATE} waydroid init -s GAPPS || ${ELEVATE} waydroid init
				${ELEVATE} systemctl start waydroid-container 2> "/dev/null" || ${ELEVATE} rc-service waydroid-container start 2> "/dev/null" || true
				waydroid session start > "/dev/null" 2>&1 &
				[ "${_vm_gui}" -eq 1 ] && waydroid show-full-ui > "/dev/null" 2>&1 &
				_save_ad_state "waydroid"
				_ui_ok "Android (Waydroid) pronto!"
				;;
			emulator)
				_sdk="$(_resolve_sdk || true)"
				[ -n "${_sdk}" ] || { _ui_err "Android SDK não encontrado (defina ANDROID_HOME)."; exit 1; }
				_sdkmgr="${_sdk}/cmdline-tools/latest/bin/sdkmanager"
				_avdmgr="${_sdk}/cmdline-tools/latest/bin/avdmanager"
				_emu="${_sdk}/emulator/emulator"
				_pkg="$("${_sdkmgr}" --list 2> "/dev/null" | awk '/system-images;android-[0-9]+;google_apis;x86_64/{print $1}' | sort -V | tail -n 1 || true)"
				[ -n "${_pkg}" ] || { _ui_err "Nenhuma system-image x86_64 encontrada via sdkmanager."; exit 1; }
				yes | "${_sdkmgr}" "${_pkg}" > "/dev/null"
				printf 'no\n' | "${_avdmgr}" create avd -n "${_vm_name}" -k "${_pkg}" --force > "/dev/null"
				_eflags="-no-boot-anim"
				[ "${_vm_gui}" -eq 0 ] && _eflags="${_eflags} -no-window -no-audio"
				# shellcheck disable=SC2086
				nohup "${_emu}" -avd "${_vm_name}" ${_eflags} > "/dev/null" 2>&1 &
				_save_ad_state "127.0.0.1"
				_ui_ok "Android Emulator (${_vm_name}, ${_pkg}) iniciado (${_mode_lbl})!"
				;;
			x86)
				_iso="$(_resolve_android_x86_iso)"
				_ip="$(_vm_alloc_ip "lx" "${_vm_name}")"
				case "${DETECTED_OS}" in
					freebsd) sh "${_setup_root}/common/vm/backend-bhyve.sh" create "${_vm_name}" "lx" "${_iso}" "root" "${_ip}" "${_ram}" "${_cpus}" "${_disk}" ;;
					linux)   sh "${_setup_root}/common/vm/backend-kvm.sh" create "${_vm_name}" "lx" "${_iso}" "root" "${_ip}" "${_ram}" "${_cpus}" "${_disk}" ;;
					illumos) sh "${_setup_root}/common/vm/backend-illumos-bhyve.sh" create "${_vm_name}" "lx" "${_iso}" "root" "${_ip}" "${_ram}" "${_cpus}" "${_disk}" ;;
					macos|netbsd) sh "${_setup_root}/common/vm/backend-qemu.sh" create "${_vm_name}" "lx" "${_iso}" "root" "127.0.0.1" "${_ram}" "${_cpus}" "${_disk}" ;;
					openbsd) sh "${_setup_root}/common/vm/backend-vmm.sh" create "${_vm_name}" "lx" "${_iso}" "root" "${_ip}" "${_ram}" "${_cpus}" "${_disk}" ;;
					windows) _ui_err "Para Android-x86 no Windows use --engine emulator ou Hyper-V ISO manual."; exit 1 ;;
				esac
				_save_ad_state "${_ip}"
				_ui_ok "Android-x86 (${_vm_name}) provisionado (${_mode_lbl}, IP=${_ip})!"
				;;
		esac
		;;
	start)
		case "${_engine}" in
			waydroid) ${ELEVATE} systemctl start waydroid-container 2> "/dev/null" || true; waydroid session start > "/dev/null" 2>&1 & [ "${_vm_gui}" -eq 1 ] && waydroid show-full-ui > "/dev/null" 2>&1 & ;;
			emulator) _sdk="$(_resolve_sdk)"; _eflags=""; [ "${_vm_gui}" -eq 0 ] && _eflags="-no-window -no-audio"; nohup "${_sdk}/emulator/emulator" -avd "${_vm_name}" ${_eflags} > "/dev/null" 2>&1 & ;;
			x86)      case "${DETECTED_OS}" in freebsd) ${ELEVATE} vm start "${_vm_name}" ;; linux) virsh start "${_vm_name}" ;; macos|netbsd) sh "${_setup_root}/common/vm/backend-qemu.sh" start "${_vm_name}" ;; openbsd) ${ELEVATE} vmctl start "${_vm_name}" ;; esac ;;
		esac
		;;
	stop)
		case "${_engine}" in
			waydroid) waydroid session stop 2> "/dev/null" || true; ${ELEVATE} systemctl stop waydroid-container 2> "/dev/null" || true ;;
			emulator) command -v adb > "/dev/null" 2>&1 && adb emu kill > "/dev/null" 2>&1 || true ;;
			x86)      case "${DETECTED_OS}" in freebsd) ${ELEVATE} vm stop "${_vm_name}" ;; linux) virsh shutdown "${_vm_name}" ;; macos|netbsd) sh "${_setup_root}/common/vm/backend-qemu.sh" stop "${_vm_name}" ;; openbsd) ${ELEVATE} vmctl stop "${_vm_name}" ;; esac ;;
		esac
		;;
	restart) "$0" stop "${_vm_name}" --engine "${_engine}" 2> "/dev/null" || true; sleep 1; "$0" start "${_vm_name}" --engine "${_engine}" ;;
	status)
		case "${_engine}" in
			waydroid) waydroid status ;;
			emulator|x86) command -v adb > "/dev/null" 2>&1 && adb devices -l || _ui_info "Engine=${_engine}, VM=${_vm_name}" ;;
		esac
		;;
	console|adb)
		command -v adb > "/dev/null" 2>&1 || { _ui_err "adb não encontrado no PATH."; exit 1; }
		if [ -n "${_adb_args}" ]; then adb ${_adb_args}; else adb shell; fi
		;;
	ip) [ -r "${_state_file}" ] && . "${_state_file}"; printf '%s\n' "${AD_IP:-127.0.0.1}" ;;
	destroy)
		_farg=""; [ "${_force}" -eq 1 ] && _farg="--force"
		case "${_engine}" in
			waydroid) waydroid session stop 2> "/dev/null" || true; ${ELEVATE} waydroid container stop 2> "/dev/null" || true ;;
			emulator) _sdk="$(_resolve_sdk || true)"; [ -n "${_sdk}" ] && "${_sdk}/cmdline-tools/latest/bin/avdmanager" delete avd -n "${_vm_name}" || true ;;
			x86)      case "${DETECTED_OS}" in freebsd) sh "${_setup_root}/common/vm/backend-bhyve.sh" destroy "${_vm_name}" ${_farg} ;; linux) sh "${_setup_root}/common/vm/backend-kvm.sh" destroy "${_vm_name}" ${_farg} ;; macos|netbsd) sh "${_setup_root}/common/vm/backend-qemu.sh" destroy "${_vm_name}" ${_farg} ;; openbsd) sh "${_setup_root}/common/vm/backend-vmm.sh" destroy "${_vm_name}" ${_farg} ;; illumos) sh "${_setup_root}/common/vm/backend-illumos-bhyve.sh" destroy "${_vm_name}" ${_farg} ;; esac ;;
		esac
		rm -f "${_state_file}" 2> "/dev/null" || true
		;;
	*) _ui_err "Ação desconhecida: ${_action}"; exit 1 ;;
esac
