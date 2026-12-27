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
. "${_setup_root}/common/vm/qemu-helpers.sh"

_vm_require_bare_metal "android" || exit 1

_action="${1:-}"
_vm_name="${2:-${ANDROID_VM_NAME:-android}}"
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
	[ -n "${_url}" ] || _url="$(curl -fsSL --connect-timeout 10 "https://sourceforge.net/projects/blissos-x86/rss?path=/Official" 2> "/dev/null" | grep -oE 'https://sourceforge\.net/projects/blissos-x86/files/Official/BlissOS[0-9]+/FOSS/Generic/Bliss-v[0-9.]+-x86_64-OFFICIAL-foss-[0-9]+\.iso/download' | sort -Vu | tail -n 1 || true)"
	[ -n "${_url}" ] || _url="$(curl -fsSL --connect-timeout 10 "https://sourceforge.net/projects/android-x86/rss" 2> "/dev/null" | grep -oE 'https://sourceforge\.net/projects/android-x86/files/[^"<]+x86_64[^"<]+\.iso/download' | sort -Vu | tail -n 1 || true)"
	[ -n "${_url}" ] || { _ui_err "Informe --iso <caminho.iso> ou defina ANDROID_ISO_URL para Android-x86/Bliss OS."; return 1; }
	mkdir -p "${_cdir}"
	_ui_step "Baixando ISO oficial Android-x86/Bliss OS..." >&2
	curl -fL --connect-timeout 15 --retry 3 --retry-delay 2 -C - -o "${_ipath}.part" "${_url}"
	mv -f "${_ipath}.part" "${_ipath}"
	printf '%s\n' "${_ipath}"
}

_ad_x86_create() {
	_iso="$1"; _ip="$2"; _ram_mb="4096"
	case "${_ram}" in *[Gg]) _ram_mb=$((${_ram%[Gg]} * 1024)) ;; *[Mm]) _ram_mb="${_ram%[Mm]}" ;; esac
	case "${DETECTED_OS}" in
		freebsd)
			_vroot="/$(sysrc -qn vm_dir 2> "/dev/null" | sed 's|^zfs:||; s|^/||')"; [ -d "${_vroot}" ] || _vroot="/zroot/vm"
			_vdir="${_vroot}/${_vm_name}"; ${ELEVATE} mkdir -p "${_vdir}"; ${ELEVATE} truncate -s "${_disk}" "${_vdir}/disk0.img"
			{ printf 'loader="uefi"\ncpu=%s\nmemory=%s\nbhyve_options="-w"\nnetwork0_type="virtio-net"\nnetwork0_switch="public"\ndisk0_type="virtio-blk"\ndisk0_name="disk0.img"\ndisk1_type="ahci-cd"\ndisk1_name="%s"\ndisk1_dev="custom"\n' "${_cpus}" "${_ram}" "${_iso}"
			  [ "${_vm_gui}" -eq 1 ] && printf 'graphics="yes"\nxhci_mouse="yes"\n'; printf 'utctime="yes"\n'
			} | ${ELEVATE} tee "${_vdir}/${_vm_name}.conf" > "/dev/null"; ${ELEVATE} vm start "${_vm_name}" ;;
		linux)
			_pool="/var/lib/libvirt/images"; ${ELEVATE} qemu-img create -f qcow2 "${_pool}/${_vm_name}.qcow2" "${_disk}" > "/dev/null"
			_kgfx="--graphics none --console pty,target_type=serial"; [ "${_vm_gui}" -eq 1 ] && _kgfx="--graphics spice,listen=127.0.0.1 --video virtio"
			# shellcheck disable=SC2086
			${ELEVATE} virt-install --connect "${LIBVIRT_DEFAULT_URI:-qemu:///system}" --name "${_vm_name}" --memory "${_ram_mb}" --vcpus "${_cpus}" --boot uefi --cdrom "${_iso}" --disk "path=${_pool}/${_vm_name}.qcow2,format=qcow2,bus=virtio" --network network=default,model=virtio --os-variant generic ${_kgfx} --noautoconsole ;;
		macos|netbsd|windows)
			_qdir="${XDG_DATA_HOME:-${HOME}/.local/share}/vms/${_vm_name}"
			mkdir -p "${_qdir}"
			_qimg_ad="$(_qemu_img_bin)"
			"${_qimg_ad}" create -f qcow2 "${_qdir}/disk0.qcow2" "${_disk}" > "/dev/null"
			printf 'VM_GUEST="ad"\nVM_RAM="%s"\nVM_CPUS="%s"\nVM_GUI="%s"\n' "${_ram}" "${_cpus}" "${_vm_gui}" >| "${_qdir}/vm.env"
			_qbin="$(_resolve_qemu_tool "qemu-system-x86_64")"
			_acc="nvmm"; _cpu="host"
			case "${DETECTED_OS}" in
				macos)   _acc="hvf" ;;
				windows) _acc="whpx"; _cpu="max" ;;
			esac
			_disp="-display none"; [ "${_vm_gui}" -eq 1 ] && _disp="-display default -device virtio-vga"
			_wdisk_ad="$(_win_path "${_qdir}/disk0.qcow2")"
			_wiso_ad="$(_win_path "${_iso}")"
			_wpid_ad="$(_win_path "${_qdir}/qemu.pid")"
			if [ "${DETECTED_OS}" = "windows" ]; then
				# shellcheck disable=SC2086
				"${_qbin}" -machine "q35,accel=${_acc}" -cpu "${_cpu}" -smp "${_cpus}" -m "${_ram}" \
					-drive "file=${_wdisk_ad},format=qcow2,if=virtio" -cdrom "${_wiso_ad}" \
					-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:5555-:5555" -device "virtio-net-pci,netdev=net0" \
					${_disp} -pidfile "${_wpid_ad}" > "${_qdir}/qemu.log" 2>&1 &
				_ad_bg=$!; _ad_wait=0
				while [ "${_ad_wait}" -lt 25 ]; do
					[ -s "${_qdir}/qemu.pid" ] && break
					_is_pid_running "${_ad_bg}" || break
					sleep 0.2; _ad_wait=$((_ad_wait + 1))
				done
				[ -s "${_qdir}/qemu.pid" ] || printf '%s\n' "${_ad_bg}" >| "${_qdir}/qemu.pid"
			else
				# shellcheck disable=SC2086
				"${_qbin}" -machine "q35,accel=${_acc}" -cpu "${_cpu}" -smp "${_cpus}" -m "${_ram}" \
					-drive "file=${_wdisk_ad},format=qcow2,if=virtio" -cdrom "${_wiso_ad}" \
					-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:5555-:5555" -device "virtio-net-pci,netdev=net0" \
					${_disp} -pidfile "${_wpid_ad}" -daemonize
			fi
			;;
		illumos)
			_pool="$(zpool list -H -o name 2> "/dev/null" | head -n 1 || echo "rpool")"
			${ELEVATE} zfs create -p "${_pool}/zones/${_vm_name}" 2> "/dev/null" || true
			${ELEVATE} zfs create -V "${_disk}" "${_pool}/zones/${_vm_name}/root" 2> "/dev/null" || true
			_vjson=""; [ "${_vm_gui}" -eq 1 ] && _vjson=', "vnc": "on"'
			printf '{"brand":"bhyve","zonename":"%s","zonepath":"/zones/%s","autoboot":"false","ram":"%s","vcpus":"%s","bootdisk":{"path":"%s/zones/%s/root"},"cdrom":"%s"%s}\n' \
				"${_vm_name}" "${_vm_name}" "${_ram}" "${_cpus}" "${_pool}" "${_vm_name}" "${_iso}" "${_vjson}" | ${ELEVATE} zadm create -b bhyve "${_vm_name}"
			${ELEVATE} zadm start "${_vm_name}"
			;;
		openbsd)
			_vimg="${VMM_DIR:-/var/vmm}/${_vm_name}/disk.qcow2"
			${ELEVATE} mkdir -p "${VMM_DIR:-/var/vmm}/${_vm_name}"
			${ELEVATE} vmctl create -s "${_disk}" "${_vimg}"
			printf 'vm "%s" {\n\tmemory %s\n\tdisk "%s"\n\tcdrom "%s"\n\tlocal interface\n}\n' "${_vm_name}" "${_ram}" "${_vimg}" "${_iso}" | ${ELEVATE} tee -a "/etc/vm.conf" > "/dev/null"
			${ELEVATE} vmctl reload && ${ELEVATE} vmctl start "${_vm_name}"
			;;
	esac
}

case "${_action}" in
	create)
		if [ "${_dry_run}" -eq 1 ]; then
			_ui_ok "Dry-run android (ad -> ${_vm_name}, host=${DETECTED_OS}, engine=${_engine}, mode=${_mode_lbl}, ram=${_ram}, cpus=${_cpus}, disk=${_disk})."
			exit 0
		fi
		case "${_engine}" in
			waydroid)
				command -v waydroid > "/dev/null" 2>&1 || { _ui_err "Waydroid não encontrado."; exit 1; }
				[ -d "/var/lib/waydroid/images" ] || ${ELEVATE} waydroid init -s GAPPS || ${ELEVATE} waydroid init
				${ELEVATE} systemctl start waydroid-container 2> "/dev/null" || ${ELEVATE} rc-service waydroid-container start 2> "/dev/null" || true
				waydroid session start > "/dev/null" 2>&1 &
				[ "${_vm_gui}" -eq 1 ] && waydroid show-full-ui > "/dev/null" 2>&1 &
				_save_ad_state "waydroid"; _ui_ok "Android (Waydroid) pronto!" ;;
			emulator)
				_sdk="$(_resolve_sdk || true)"
				[ -n "${_sdk}" ] || { _ui_err "Android SDK não encontrado (defina ANDROID_HOME)."; exit 1; }
				_sdkmgr="${_sdk}/cmdline-tools/latest/bin/sdkmanager"; _avdmgr="${_sdk}/cmdline-tools/latest/bin/avdmanager"; _emu="${_sdk}/emulator/emulator"
				_pkg="$("${_sdkmgr}" --list 2> "/dev/null" | awk '/system-images;android-[0-9]+;google_apis;x86_64/{print $1}' | sort -V | tail -n 1 || true)"
				[ -n "${_pkg}" ] || { _ui_err "Nenhuma system-image x86_64 encontrada via sdkmanager."; exit 1; }
				yes | "${_sdkmgr}" "${_pkg}" > "/dev/null"
				printf 'no\n' | "${_avdmgr}" create avd -n "${_vm_name}" -k "${_pkg}" --force > "/dev/null"
				_eflags="-no-boot-anim"; [ "${_vm_gui}" -eq 0 ] && _eflags="${_eflags} -no-window -no-audio"
				# shellcheck disable=SC2086
				nohup "${_emu}" -avd "${_vm_name}" ${_eflags} > "/dev/null" 2>&1 &
				_save_ad_state "127.0.0.1"; _ui_ok "Android Emulator (${_vm_name}, ${_pkg}) iniciado (${_mode_lbl})!" ;;
			x86)
				_iso="$(_resolve_android_x86_iso)"; _ip="$(_vm_alloc_ip "lx" "${_vm_name}")"
				_ad_x86_create "${_iso}" "${_ip}"; _save_ad_state "${_ip}"
				_ui_ok "Android-x86 (${_vm_name}) provisionado (${_mode_lbl}, IP=${_ip})!" ;;
		esac ;;
	start)
		case "${_engine}" in
			waydroid) ${ELEVATE} systemctl start waydroid-container 2> "/dev/null" || true; waydroid session start > "/dev/null" 2>&1 & [ "${_vm_gui}" -eq 1 ] && waydroid show-full-ui > "/dev/null" 2>&1 & ;;
			emulator) _sdk="$(_resolve_sdk)"; _eflags=""; [ "${_vm_gui}" -eq 0 ] && _eflags="-no-window -no-audio"; nohup "${_sdk}/emulator/emulator" -avd "${_vm_name}" ${_eflags} > "/dev/null" 2>&1 & ;;
			x86)      case "${DETECTED_OS}" in freebsd) ${ELEVATE} vm start "${_vm_name}" ;; linux) virsh start "${_vm_name}" ;; macos|netbsd|windows) sh "${_setup_root}/common/vm/backend-qemu.sh" start "${_vm_name}" ;; openbsd) ${ELEVATE} vmctl start "${_vm_name}" ;; esac ;;
		esac ;;
	stop)
		case "${_engine}" in
			waydroid) waydroid session stop 2> "/dev/null" || true; ${ELEVATE} systemctl stop waydroid-container 2> "/dev/null" || true ;;
			emulator) command -v adb > "/dev/null" 2>&1 && adb emu kill > "/dev/null" 2>&1 || true ;;
			x86)      case "${DETECTED_OS}" in freebsd) ${ELEVATE} vm stop "${_vm_name}" ;; linux) virsh shutdown "${_vm_name}" ;; macos|netbsd|windows) sh "${_setup_root}/common/vm/backend-qemu.sh" stop "${_vm_name}" ;; openbsd) ${ELEVATE} vmctl stop "${_vm_name}" ;; esac ;;
		esac ;;
	restart) "$0" stop "${_vm_name}" --engine "${_engine}" 2> "/dev/null" || true; sleep 1; "$0" start "${_vm_name}" --engine "${_engine}" ;;
	status)
		case "${_engine}" in
			waydroid) waydroid status ;;
			emulator|x86) command -v adb > "/dev/null" 2>&1 && adb devices -l || _ui_info "Engine=${_engine}, VM=${_vm_name}" ;;
		esac ;;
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
			x86)      case "${DETECTED_OS}" in freebsd) sh "${_setup_root}/common/vm/backend-bhyve.sh" destroy "${_vm_name}" ${_farg} ;; linux) sh "${_setup_root}/common/vm/backend-kvm.sh" destroy "${_vm_name}" ${_farg} ;; macos|netbsd|windows) sh "${_setup_root}/common/vm/backend-qemu.sh" destroy "${_vm_name}" ${_farg} ;; openbsd) sh "${_setup_root}/common/vm/backend-vmm.sh" destroy "${_vm_name}" ${_farg} ;; illumos) sh "${_setup_root}/common/vm/backend-illumos-bhyve.sh" destroy "${_vm_name}" ${_farg} ;; esac ;;
		esac
		rm -f "${_state_file}" 2> "/dev/null" || true
		;;
	*) _ui_err "Ação desconhecida: ${_action}"; exit 1 ;;
esac
