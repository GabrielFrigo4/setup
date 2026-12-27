#!/usr/bin/env sh
# ----------------------------------------------------------------
# Helpers: QEMU Process Launch & Windows Guest Creation
# ----------------------------------------------------------------
set -eu

_launch_qemu_with_accel() {
	_accel="$1"
	_net_extra="${2:-}"
	_mach="q35"
	case "${_accel}" in
		whpx*|tcg) _cpu="max" ;;
		*)         _cpu="host" ;;
	esac
	_ser_port="${_cfg_ser_port:-$((_cfg_port + 2000))}"
	_wdisk="$(_win_path "${_vm_dir}/disk0.qcow2")"
	_wpid="$(_win_path "${_vm_dir}/qemu.pid")"
	_slog="$(_win_path "${_vm_dir}/serial.log")"
	set -- -machine "${_mach},accel=${_accel}" -cpu "${_cpu}" -smp "${_cfg_cpus}" -m "${_cfg_ram}"
	if [ "${_arch}" = "arm64" ] || [ "${_cfg_guest}" = "ob" ] || [ "${_cfg_guest}" = "nb" ]; then
		_ucode="$(_find_uefi_code || true)"
		if [ "${_arch}" = "arm64" ]; then
			set -- -machine "virt,accel=${_accel}" -cpu "${_cpu}" -smp "${_cfg_cpus}" -m "${_cfg_ram}"
			[ -n "${_ucode}" ] && set -- "$@" -bios "$(_win_path "${_ucode}")"
		elif [ -n "${_ucode}" ]; then
			set -- "$@" -drive "if=pflash,format=raw,readonly=on,file=$(_win_path "${_ucode}")"
		fi
	fi
	set -- "$@" -drive "file=${_wdisk},format=qcow2,if=virtio"
	if [ -n "${_cfg_install_iso:-}" ] && [ -f "${_cfg_install_iso}" ]; then
		set -- "$@" -cdrom "$(_win_path "${_cfg_install_iso}")" -boot once=d
		[ -f "${_vm_dir}/cidata.iso" ] && set -- "$@" -drive "file=$(_win_path "${_vm_dir}/cidata.iso"),media=cdrom,readonly=on"
	elif [ -f "${_vm_dir}/cidata.iso" ]; then
		set -- "$@" -cdrom "$(_win_path "${_vm_dir}/cidata.iso")"
	fi
	set -- "$@" -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_cfg_port}-:22${_net_extra}" -device "virtio-net-pci,netdev=net0"
	if [ "${_cfg_gui}" = "1" ]; then
		set -- "$@" -display default -device virtio-vga
	elif [ "${_cfg_guest}" = "nb" ]; then
		set -- "$@" -display none -vga none
	else
		set -- "$@" -display none
	fi
	if _is_win_host; then
		rm -f "${_vm_dir}/qemu.pid"
		printf '%s\n' "${_ser_port}" >| "${_vm_dir}/serial.port"
		"${_qbin}" "$@" -chardev "socket,id=ser0,host=127.0.0.1,port=${_ser_port},server=on,wait=off,logfile=${_slog},logappend=on" -serial "chardev:ser0" -pidfile "${_wpid}" > "${_vm_dir}/qemu.log" 2>&1 &
		_lq_bg=$!
		_lq_wait=0
		while [ "${_lq_wait}" -lt 25 ]; do
			if [ -s "${_vm_dir}/qemu.pid" ]; then
				_lq_pid="$(cat "${_vm_dir}/qemu.pid" 2> "/dev/null" || true)"
				_is_pid_running "${_lq_pid}" && return 0
			fi
			_is_pid_running "${_lq_bg}" || break
			sleep 0.2
			_lq_wait=$((_lq_wait + 1))
		done
		if _is_pid_running "${_lq_bg}"; then
			printf '%s\n' "${_lq_bg}" >| "${_vm_dir}/qemu.pid"
			return 0
		fi
		rm -f "${_vm_dir}/qemu.pid"
		return 1
	else
		"${_qbin}" "$@" -chardev "socket,id=ser0,path=${_vm_dir}/console.sock,server=on,wait=off,logfile=${_slog},logappend=on" -serial "chardev:ser0" -pidfile "${_wpid}" -daemonize
	fi
}

_qemu_create_wn() {
	"${_qimg}" create -f qcow2 "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
	_virtio_iso="${VM_VIRTIO_ISO:-}"
	_vm_build_windows_unattend_iso "${_vm_name}" "${_vm_user}" "" "" "${_vm_dir}/autounattend.iso"
	_qbin="$(_qemu_bin)"; _accel="$(_qemu_accel)" || exit 1
	case "${_accel}" in whpx*|tcg) _cpu="max" ;; *) _cpu="host" ;; esac
	_mach="q35"; [ "${_arch}" = "arm64" ] && _mach="virt"
	_ucode="$(_find_uefi_code || true)"
	_wpid="$(_win_path "${_vm_dir}/qemu.pid")"
	_slog="$(_win_path "${_vm_dir}/serial.log")"
	set -- -machine "${_mach},accel=${_accel}" -cpu "${_cpu}" -smp "${_cfg_cpus:-${_cpus}}" -m "${_cfg_ram:-${_ram}}"
	[ -n "${_ucode}" ] && set -- "$@" -bios "$(_win_path "${_ucode}")"
	set -- "$@" -drive "file=$(_win_path "${_vm_dir}/disk0.qcow2"),format=qcow2,if=virtio" \
		-drive "file=$(_win_path "${_img_path}"),media=cdrom,readonly=on"
	[ -n "${_virtio_iso}" ] && set -- "$@" -drive "file=$(_win_path "${_virtio_iso}"),media=cdrom,readonly=on"
	set -- "$@" -drive "file=$(_win_path "${_vm_dir}/autounattend.iso"),media=cdrom,readonly=on" \
		-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_port}-:22" -device "virtio-net-pci,netdev=net0" \
		-display none
	if _is_win_host; then
		_ser_port="${_cfg_ser_port:-${_ser_port:-$((_port + 2000))}}"
		printf '%s\n' "${_ser_port}" >| "${_vm_dir}/serial.port"
		"${_qbin}" "$@" -chardev "socket,id=ser0,host=127.0.0.1,port=${_ser_port},server=on,wait=off,logfile=${_slog},logappend=on" -serial "chardev:ser0" -pidfile "${_wpid}" > "${_vm_dir}/qemu.log" 2>&1 &
		_wn_bg=$!
		_wn_wait=0
		while [ "${_wn_wait}" -lt 25 ]; do
			[ -s "${_vm_dir}/qemu.pid" ] && break
			_is_pid_running "${_wn_bg}" || break
			sleep 0.2
			_wn_wait=$((_wn_wait + 1))
		done
		[ -s "${_vm_dir}/qemu.pid" ] || printf '%s\n' "${_wn_bg}" >| "${_vm_dir}/qemu.pid"
	else
		"${_qbin}" "$@" -chardev "socket,id=ser0,path=${_vm_dir}/console.sock,server=on,wait=off,logfile=${_slog},logappend=on" -serial "chardev:ser0" -pidfile "${_wpid}" -daemonize
	fi
	_ui_sub "Windows unattended em instalação via QEMU (127.0.0.1:${_port})..."
}
