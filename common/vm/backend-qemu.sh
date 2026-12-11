#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: macOS HVF & NetBSD NVMM QEMU VM Lifecycle
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"

_vm_require_bare_metal "qemu" || exit 1

_action="${1:-}"
_vm_name="${2:-}"
[ "$#" -ge 2 ] && shift 2 || { _ui_err "Uso: backend-qemu.sh <create|start|stop|restart|status|console|ensure|ip|port|snapshot|destroy> <nome>"; exit 1; }

_vms_root="${XDG_DATA_HOME:-${HOME}/.local/share}/vms"
_vm_dir="${_vms_root}/${_vm_name}"
_arch="$(_vm_host_arch)"
_os="$(_detect_os)"

_qemu_bin() {
	[ "${_arch}" = "arm64" ] && echo "qemu-system-aarch64" || echo "qemu-system-x86_64"
}

_qemu_accel() {
	case "${_os}" in
		macos)  echo "hvf" ;;
		netbsd) echo "nvmm" ;;
		linux)  echo "kvm" ;;
		*)      echo "tcg" ;;
	esac
}

_default_port() {
	case "${1:-lx}" in
		lx) echo "2222" ;; fb) echo "2223" ;; ob) echo "2224" ;; nb) echo "2225" ;; il) echo "2226" ;; *) echo "2229" ;;
	esac
}

_read_cfg() {
	[ -f "${_vm_dir}/vm.env" ] && . "${_vm_dir}/vm.env"
	_cfg_guest="${VM_GUEST:-${1:-lx}}"
	_cfg_port="${VM_SSH_PORT:-$(_default_port "${_cfg_guest}")}"
	_cfg_ram="${VM_RAM:-2G}"
	_cfg_cpus="${VM_CPUS:-2}"
}

_is_running() {
	[ -f "${_vm_dir}/qemu.pid" ] || return 1
	_pid="$(cat "${_vm_dir}/qemu.pid" 2> "/dev/null" || true)"
	[ -n "${_pid}" ] && kill -0 "${_pid}" 2> "/dev/null"
}

_find_uefi_code() {
	for _p in \
		"/opt/homebrew/share/qemu/edk2-aarch64-code.fd" \
		"/opt/homebrew/share/qemu/edk2-x86_64-code.fd" \
		"/usr/local/share/qemu/edk2-x86_64-code.fd" \
		"/usr/pkg/share/qemu/edk2-x86_64-code.fd" \
		"/usr/share/OVMF/OVMF_CODE.fd"; do
		[ -f "${_p}" ] && { echo "${_p}"; return 0; }
	done
	return 1
}

_launch_qemu() {
	_read_cfg "${1:-lx}"
	_qbin="$(_qemu_bin)"
	command -v "${_qbin}" > "/dev/null" 2>&1 || { _ui_err "${_qbin} não encontrado."; return 1; }
	_accel="$(_qemu_accel)"
	_mach="q35"
	_cpu="host"
	_bios_args=""
	if [ "${_arch}" = "arm64" ]; then
		_mach="virt"
		_ucode="$(_find_uefi_code || true)"
		[ -n "${_ucode}" ] && _bios_args="-bios ${_ucode}"
	fi
	_cd_arg=""
	[ -f "${_vm_dir}/cidata.iso" ] && _cd_arg="-cdrom ${_vm_dir}/cidata.iso"
	# shellcheck disable=SC2086
	"${_qbin}" -machine "${_mach},accel=${_accel}" -cpu "${_cpu}" -smp "${_cfg_cpus}" -m "${_cfg_ram}" \
		${_bios_args} \
		-drive "file=${_vm_dir}/disk0.qcow2,format=qcow2,if=virtio" ${_cd_arg} \
		-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_cfg_port}-:22" \
		-device "virtio-net-pci,netdev=net0" \
		-display none -serial "unix:${_vm_dir}/console.sock,server=on,wait=off" \
		-pidfile "${_vm_dir}/qemu.pid" -daemonize
}

case "${_action}" in
	create)
		_guest_id="$1"; _img_path="$2"; _vm_user="$3"; _vm_ip="$4"; _ram="$5"; _cpus="$6"; _disk="$7"
		[ -d "${_vm_dir}" ] && { _ui_err "VM '${_vm_name}' já existe em ${_vm_dir}."; exit 1; }
		mkdir -p "${_vm_dir}"
		_port="$(_default_port "${_guest_id}")"
		cat <<- EOF >| "${_vm_dir}/vm.env"
			VM_GUEST="${_guest_id}"
			VM_USER="${_vm_user}"
			VM_SSH_PORT="${_port}"
			VM_RAM="${_ram}"
			VM_CPUS="${_cpus}"
		EOF
		if [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "il" ]; then
			cp "${_img_path}" "${_vm_dir}/disk0.qcow2"
			qemu-img resize "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_vm_clean_known_hosts "127.0.0.1" "${_port}"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "" "" "${_vm_dir}/cidata.iso"
			_launch_qemu "${_guest_id}"
			_w=0
			while [ "${_w}" -lt 45 ]; do
				if ssh -p "${_port}" -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_vm_user}@127.0.0.1" true > "/dev/null" 2>&1; then
					break
				fi
				sleep 2; _w=$((_w + 1))
			done
			rm -f "${_vm_dir}/cidata.iso" 2> "/dev/null" || true
		elif [ "${_guest_id}" = "nb" ]; then
			qemu-img convert -f raw -O qcow2 "${_img_path}" "${_vm_dir}/disk0.qcow2"
			qemu-img resize "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_qbin="$(_qemu_bin)"
			python3 "${_setup_root}/common/vm/serial-provision.py" \
				--guest nb --user "${_vm_user}" --pubkey "${_pubkey}" -- \
				"${_qbin}" -machine "q35,accel=$(_qemu_accel)" -cpu host -smp "${_cpus}" -m "${_ram}" \
				-drive "file=${_vm_dir}/disk0.qcow2,format=qcow2,if=virtio" \
				-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_port}-:22" -device "virtio-net-pci,netdev=net0" \
				-nographic
			_launch_qemu "${_guest_id}"
		else
			qemu-img create -f qcow2 "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_qbin="$(_qemu_bin)"
			python3 "${_setup_root}/common/vm/serial-provision.py" \
				--guest ob --user "${_vm_user}" --pubkey "${_pubkey}" -- \
				"${_qbin}" -machine "q35,accel=$(_qemu_accel)" -cpu host -smp "${_cpus}" -m "${_ram}" \
				-drive "file=${_vm_dir}/disk0.qcow2,format=qcow2,if=virtio" \
				-drive "file=${_img_path},format=raw,if=virtio" \
				-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_port}-:22" -device "virtio-net-pci,netdev=net0" \
				-nographic
			_launch_qemu "${_guest_id}"
			_vm_postboot_openbsd "${_vm_user}" "127.0.0.1" "${_port}" || true
		fi
		_ui_ok "VM '${_vm_name}' provisionada via QEMU (127.0.0.1:${_port})!"
		;;
	start)   _is_running || _launch_qemu "${1:-lx}" ;;
	ensure)
		_read_cfg "${1:-lx}"
		_is_running || _launch_qemu "${_cfg_guest}"
		_w=0
		while [ "${_w}" -lt 30 ]; do
			nc -z -w 1 127.0.0.1 "${_cfg_port}" > "/dev/null" 2>&1 && exit 0
			sleep 1; _w=$((_w + 1))
		done
		;;
	stop)
		if _is_running; then kill "$(cat "${_vm_dir}/qemu.pid")" 2> "/dev/null" || true; fi
		rm -f "${_vm_dir}/qemu.pid"
		;;
	restart) "$0" stop "${_vm_name}"; sleep 1; "$0" start "${_vm_name}" "${1:-lx}" ;;
	status)  if _is_running; then _ui_ok "${_vm_name}: running (PID $(cat "${_vm_dir}/qemu.pid"))"; else _ui_info "${_vm_name}: stopped"; fi ;;
	console)
		[ -S "${_vm_dir}/console.sock" ] || { _ui_err "Socket serial ausente para '${_vm_name}'."; exit 1; }
		socat -,raw,echo=0 "UNIX-CONNECT:${_vm_dir}/console.sock"
		;;
	port)    _read_cfg "${1:-lx}"; echo "${_cfg_port}" ;;
	ip)      echo "127.0.0.1" ;;
	snapshot)
		_snap="${1:-snap-$(date +%Y%m%d-%H%M%S)}"
		qemu-img snapshot -c "${_snap}" "${_vm_dir}/disk0.qcow2"
		_ui_ok "Snapshot QEMU criado: ${_snap}"
		;;
	destroy)
		_force=0
		[ "${1:-}" = "--force" ] || [ "${1:-}" = "-f" ] && _force=1
		if [ "${_force}" -eq 0 ]; then
			printf "Remover VM QEMU '%s' em %s? [s/N]: " "${_vm_name}" "${_vm_dir}"
			read -r _ans || _ans="n"
			case "${_ans}" in s|S|y|Y) ;; *) _ui_info "Cancelado."; exit 0 ;; esac
		fi
		_read_cfg "lx"
		"$0" stop "${_vm_name}"
		rm -rf "${_vm_dir}"
		rmdir "${_vms_root}" 2> "/dev/null" || true
		_vm_clean_known_hosts "127.0.0.1" "${_cfg_port}"
		_ui_ok "VM '${_vm_name}' removida sem vestígios!"
		;;
	*) _ui_err "Ação desconhecida: ${_action}"; exit 1 ;;
esac
