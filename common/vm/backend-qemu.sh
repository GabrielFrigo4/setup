#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: macOS HVF & NetBSD NVMM QEMU VM Lifecycle
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"
. "${_setup_root}/common/vm/openbsd-autoinstall.sh"
. "${_setup_root}/common/vm/windows-unattend.sh"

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
		lx) echo "2222" ;; fb) echo "2223" ;; ob) echo "2224" ;; nb) echo "2225" ;; ix) echo "2226" ;; *) echo "2229" ;;
	esac
}

_read_cfg() {
	[ -f "${_vm_dir}/vm.env" ] && . "${_vm_dir}/vm.env"
	_cfg_guest="${VM_GUEST:-${1:-lx}}"
	_cfg_port="${VM_SSH_PORT:-$(_default_port "${_cfg_guest}")}"
	_cfg_ram="${VM_RAM:-2G}"
	_cfg_cpus="${VM_CPUS:-2}"
	_cfg_gui="${VM_GUI:-0}"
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
	if [ "${_arch}" = "arm64" ] || [ "${_cfg_guest}" = "ob" ]; then
		[ "${_arch}" = "arm64" ] && _mach="virt"
		_ucode="$(_find_uefi_code || true)"
		[ -n "${_ucode}" ] && _bios_args="-bios ${_ucode}"
	fi
	_cd_arg=""
	[ -f "${_vm_dir}/cidata.iso" ] && _cd_arg="-cdrom ${_vm_dir}/cidata.iso"
	_net_extra="${2:-}"
	_disp_arg="-display none"
	[ "${_cfg_gui}" = "1" ] && _disp_arg="-display default -device virtio-vga"
	# shellcheck disable=SC2086
	"${_qbin}" -machine "${_mach},accel=${_accel}" -cpu "${_cpu}" -smp "${_cfg_cpus}" -m "${_cfg_ram}" \
		${_bios_args} \
		-drive "file=${_vm_dir}/disk0.qcow2,format=qcow2,if=virtio" ${_cd_arg} \
		-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_cfg_port}-:22${_net_extra}" \
		-device "virtio-net-pci,netdev=net0" \
		${_disp_arg} -serial "unix:${_vm_dir}/console.sock,server=on,wait=off" \
		-pidfile "${_vm_dir}/qemu.pid" -daemonize
}

_wait_qemu_ssh() {
	_w_user="$1"; _w_port="$2"; _w_max="${3:-64}"; _w=0
	while [ "${_w}" -lt "${_w_max}" ]; do
		if ssh -p "${_w_port}" -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_w_user}@127.0.0.1" true > "/dev/null" 2>&1; then return 0; fi
		_is_running || { _ui_err "QEMU '${_vm_name}' encerrou durante boot."; return 1; }
		[ "${_w}" -gt 0 ] && [ $((_w % 8)) -eq 0 ] && _ui_sub "Aguardando SSH QEMU '${_vm_name}' (127.0.0.1:${_w_port}) [$((_w * 2))s]..."
		sleep 2; _w=$((_w + 1))
	done
	return 1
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
			VM_GUI="${VM_GUI:-0}"
		EOF
		_vm_clean_known_hosts "127.0.0.1" "${_port}"
		if [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "ix" ]; then
			cp "${_img_path}" "${_vm_dir}/disk0.qcow2"
			qemu-img resize "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "" "" "${_vm_dir}/cidata.iso"
			_launch_qemu "${_guest_id}"
			_wait_qemu_ssh "${_vm_user}" "${_port}" 64 || _ui_warn "SSH de '${_vm_name}' (127.0.0.1:${_port}) não respondeu no tempo limite."
			rm -f "${_vm_dir}/cidata.iso" 2> "/dev/null" || true
		elif [ "${_guest_id}" = "nb" ]; then
			qemu-img convert -f raw -O qcow2 "${_img_path}" "${_vm_dir}/disk0.qcow2"
			qemu-img resize "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_launch_qemu "${_guest_id}"
			_ui_warn "NetBSD iniciado em QEMU sem PTY; conclua o 1o login em 'console' se o SSH ainda nao estiver ativo."
		elif [ "${_guest_id}" = "wn" ]; then
			qemu-img create -f qcow2 "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_virtio_iso="${VM_VIRTIO_ISO:-}"
			_vm_build_windows_unattend_iso "${_vm_name}" "${_vm_user}" "" "" "${_vm_dir}/autounattend.iso"
			_qbin="$(_qemu_bin)"
			_accel="$(_qemu_accel)"
			_mach="q35"
			[ "${_arch}" = "arm64" ] && _mach="virt"
			_ucode="$(_find_uefi_code || true)"
			_bios_args=""
			[ -n "${_ucode}" ] && _bios_args="-bios ${_ucode}"
			_cd_virtio=""
			[ -n "${_virtio_iso}" ] && _cd_virtio="-drive file=${_virtio_iso},media=cdrom,readonly=on"
			# shellcheck disable=SC2086
			"${_qbin}" -machine "${_mach},accel=${_accel}" -cpu host -smp "${_cfg_cpus:-${_cpus}}" -m "${_cfg_ram:-${_ram}}" \
				${_bios_args} \
				-drive "file=${_vm_dir}/disk0.qcow2,format=qcow2,if=virtio" \
				-drive "file=${_img_path},media=cdrom,readonly=on" \
				${_cd_virtio} \
				-drive "file=${_vm_dir}/autounattend.iso,media=cdrom,readonly=on" \
				-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_port}-:22" \
				-device "virtio-net-pci,netdev=net0" \
				-display none -serial "unix:${_vm_dir}/console.sock,server=on,wait=off" \
				-pidfile "${_vm_dir}/qemu.pid" -daemonize
			_ui_sub "Windows unattended em instalação via QEMU (127.0.0.1:${_port})..."
		else
			qemu-img create -f qcow2 "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_pxe_dir="$(mktemp -d)"
			_ob_install_ok=0
			trap '[ "${_ob_install_ok:-0}" = "0" ] && [ -s "${_pxe_dir}/http.log" ] && tail -n 16 "${_pxe_dir}/http.log" >&2 || true; _ob_pxe_server_stop' EXIT INT TERM
			_ob_prepare_pxe_dir "${_pxe_dir}" "${_img_path}" "${_vm_name}" "${_vm_user}" "${_pubkey}" "" "" "dhcp"
			_OB_PXE_DIR="${_pxe_dir}"
			${ELEVATE:-} sh -c 'echo $$ > "$1"; exec env PYTHONDONTWRITEBYTECODE=1 python3 -B -m http.server 80 --bind 127.0.0.1 --directory "$2"' \
				_ "${_pxe_dir}/http.pid" "${_pxe_dir}/http" > "${_pxe_dir}/http.log" 2>&1 &
			_OB_HTTP_PID=$!
			sleep 1
			_ob_hpid="$(cat "${_pxe_dir}/http.pid" 2> "/dev/null" || true)"
			[ -n "${_ob_hpid}" ] && ${ELEVATE:-} kill -0 "${_ob_hpid}" 2> "/dev/null" || { _ui_err "Servidor HTTP do OpenBSD falhou em 127.0.0.1:80."; exit 1; }
			_launch_qemu "${_guest_id}" ",tftp=${_pxe_dir}/tftp,bootfile=auto_install"
			_ui_sub "OpenBSD autoinstall(8) em andamento via QEMU TFTP + HTTP (zero PTY)..."
			if ! _wait_qemu_ssh "root" "${_port}" 256; then
				_ui_err "OpenBSD autoinstall(8) não concluiu via SSH em 127.0.0.1:${_port}."
				exit 1
			fi
			_ob_install_ok=1
			_ob_pxe_server_stop
			trap - EXIT INT TERM
			_vm_postboot_openbsd "${_vm_user}" "127.0.0.1" "${_port}" || true
		fi
		_ui_ok "VM '${_vm_name}' provisionada via QEMU (127.0.0.1:${_port})!"
		;;
	start)   _is_running || _launch_qemu "${1:-lx}" ;;
	ensure)
		_read_cfg "${1:-lx}"
		_is_running || _launch_qemu "${_cfg_guest}"
		_w=0
		while [ "${_w}" -lt 32 ]; do
			nc -z -w 1 127.0.0.1 "${_cfg_port}" > "/dev/null" 2>&1 && exit 0
			_is_running || { _ui_err "QEMU '${_vm_name}' parou durante ensure."; exit 1; }
			sleep 1; _w=$((_w + 1))
		done
		_ui_err "QEMU '${_vm_name}' não abriu SSH em 127.0.0.1:${_cfg_port} após 32s."; exit 1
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
		if [ "${_force}" -eq 0 ] && ! _ui_confirm "Remover VM QEMU '${_vm_name}' em ${_vm_dir}?"; then
			_ui_info "Cancelado."; exit 0
		fi
		_read_cfg "lx"
		"$0" stop "${_vm_name}"
		rm -rf "${_vm_dir}"
		rmdir "${_vms_root}" 2> "/dev/null" || true
		_vm_clean_known_hosts "127.0.0.1" "${_cfg_port}"
		_vm_state_delete "${_vm_name}"
		_ui_ok "VM '${_vm_name}' removida sem vestígios!"
		;;
	*) _ui_err "Ação desconhecida: ${_action}"; exit 1 ;;
esac
