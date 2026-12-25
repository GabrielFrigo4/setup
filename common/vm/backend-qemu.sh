#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: QEMU VM Lifecycle (WHPX, HVF, NVMM, KVM)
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

_is_win_host() { [ "${_os}" = "windows" ] || [ -n "${USERPROFILE:-}" ] || [ -n "${MSYSTEM:-}" ]; }

if _is_win_host; then
	for _qdir in "/c/Program Files/qemu" "/ucrt64/bin" "/mingw64/bin"; do
		[ -d "${_qdir}" ] && case ":${PATH}:" in *":${_qdir}:"*) ;; *) PATH="${PATH}:${_qdir}" ;; esac
	done
	export PATH
fi

_win_path() {
	if _is_win_host && command -v cygpath > "/dev/null" 2>&1; then
		cygpath -m "$1" 2> "/dev/null" || printf '%s' "$1"
	else
		printf '%s' "$1"
	fi
}

_qemu_accel() {
	_qbin_chk="$(_qemu_bin)"
	[ "${VM_ALLOW_TCG:-0}" = "1" ] && { _ui_warn "Executando QEMU em emulação por software TCG (opt-in explícito)." >&2; echo "tcg"; return 0; }
	case "${_os}" in
		macos)  echo "hvf" ;;
		netbsd) echo "nvmm" ;;
		linux)  echo "kvm" ;;
		windows)
			"${_qbin_chk}" -accel help 2> "/dev/null" | grep -qi "whpx" && { echo "whpx"; return 0; }
			_ui_err "Aceleração WHPX indisponível no QEMU. Ative com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart (ou passe --tcg / VM_ALLOW_TCG=1)." >&2; return 1 ;;
		*) _ui_err "Nenhum acelerador de hardware suportado para '${_os}' (fallback silencioso para TCG desativado; passe --tcg ou VM_ALLOW_TCG=1)." >&2; return 1 ;;
	esac
}

_default_port() {
	case "${1:-lx}" in lx) echo "2222" ;; fb) echo "2223" ;; ob) echo "2224" ;; nb) echo "2225" ;; ix) echo "2226" ;; *) echo "2229" ;; esac
}

_read_cfg() {
	[ -f "${_vm_dir}/vm.env" ] && . "${_vm_dir}/vm.env"
	_cfg_guest="${VM_GUEST:-${1:-lx}}"; _cfg_port="${VM_SSH_PORT:-$(_default_port "${_cfg_guest}")}"
	_cfg_ram="${VM_RAM:-2G}"; _cfg_cpus="${VM_CPUS:-2}"; _cfg_gui="${VM_GUI:-0}"
}

_is_pid_running() {
	_p="${1:-}"
	[ -n "${_p}" ] || return 1
	kill -0 "${_p}" 2> "/dev/null" && return 0
	if _is_win_host && command -v tasklist.exe > "/dev/null" 2>&1; then
		MSYS2_ARG_CONV_EXCL="*" tasklist.exe /FI "PID eq ${_p}" /NH 2> "/dev/null" | grep -Eq "(^|[[:space:]])${_p}([[:space:]]|$)"
		return $?
	fi
	return 1
}

_kill_pid() {
	_p="${1:-}"
	[ -n "${_p}" ] || return 0
	kill "${_p}" 2> "/dev/null" || {
		_is_win_host && command -v taskkill.exe > "/dev/null" 2>&1 && MSYS2_ARG_CONV_EXCL="*" taskkill.exe /F /PID "${_p}" > "/dev/null" 2>&1 || true
	}
}

_tcp_port_open() {
	_tp="${1:-}"
	[ -n "${_tp}" ] || return 1
	if _is_win_host || ! command -v nc > "/dev/null" 2>&1; then
		_py_tcp="$(command -v python3 2> "/dev/null" || command -v python 2> "/dev/null" || true)"
		if [ -n "${_py_tcp}" ]; then
			"${_py_tcp}" -B -c "import socket,sys; s=socket.socket(); s.settimeout(1); sys.exit(0 if s.connect_ex(('127.0.0.1',int(sys.argv[1])))==0 else 1)" "${_tp}" 2> "/dev/null"
			return $?
		fi
	fi
	command -v nc > "/dev/null" 2>&1 && nc -z -w 1 127.0.0.1 "${_tp}" > "/dev/null" 2>&1
}

_is_running() {
	[ -f "${_vm_dir}/qemu.pid" ] || return 1
	_pid="$(cat "${_vm_dir}/qemu.pid" 2> "/dev/null" || true)"
	_is_pid_running "${_pid}"
}

_find_uefi_code() {
	for _p in \
		"/opt/homebrew/share/qemu/edk2-aarch64-code.fd" \
		"/opt/homebrew/share/qemu/edk2-x86_64-code.fd" \
		"/usr/local/share/qemu/edk2-x86_64-code.fd" \
		"/usr/pkg/share/qemu/edk2-x86_64-code.fd" \
		"/c/Program Files/qemu/share/edk2-x86_64-code.fd" \
		"/ucrt64/share/qemu/edk2-x86_64-code.fd" \
		"/mingw64/share/qemu/edk2-x86_64-code.fd" \
		"/usr/share/OVMF/OVMF_CODE.fd"; do
		[ -f "${_p}" ] && { echo "${_p}"; return 0; }
	done
	return 1
}

_launch_qemu() {
	_read_cfg "${1:-lx}"
	_qbin="$(_qemu_bin)"
	command -v "${_qbin}" > "/dev/null" 2>&1 || { _ui_err "${_qbin} não encontrado."; return 1; }
	_accel="$(_qemu_accel)" || return 1
	_mach="q35"
	case "${_accel}" in
		whpx*|tcg) _cpu="max" ;;
		*)         _cpu="host" ;;
	esac
	_net_extra="${2:-}"
	_ser_port="$((_cfg_port + 2000))"
	_wdisk="$(_win_path "${_vm_dir}/disk0.qcow2")"
	_wpid="$(_win_path "${_vm_dir}/qemu.pid")"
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
	[ -f "${_vm_dir}/cidata.iso" ] && set -- "$@" -cdrom "$(_win_path "${_vm_dir}/cidata.iso")"
	set -- "$@" -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_cfg_port}-:22${_net_extra}" -device "virtio-net-pci,netdev=net0"
	if [ "${_cfg_gui}" = "1" ]; then
		set -- "$@" -display default -device virtio-vga
	elif [ "${_cfg_guest}" = "nb" ]; then
		set -- "$@" -display none -vga none
	else
		set -- "$@" -display none
	fi
	if _is_win_host; then
		printf '%s\n' "${_ser_port}" >| "${_vm_dir}/serial.port"
		"${_qbin}" "$@" -serial "tcp:127.0.0.1:${_ser_port},server=on,wait=off" -pidfile "${_wpid}" > "${_vm_dir}/qemu.log" 2>&1 &
		[ -s "${_vm_dir}/qemu.pid" ] || printf '%s\n' "$!" >| "${_vm_dir}/qemu.pid"
	else
		"${_qbin}" "$@" -serial "unix:${_vm_dir}/console.sock,server=on,wait=off" -pidfile "${_wpid}" -daemonize
	fi
}

_qemu_ssh_bin() { [ -n "${USERPROFILE:-}" ] && [ -x "/c/Windows/System32/OpenSSH/ssh.exe" ] && printf '%s' "/c/Windows/System32/OpenSSH/ssh.exe" || printf '%s' "ssh"; }

_qemu_ssh_id_opt() {
	[ -n "${USERPROFILE:-}" ] || return 0
	_qwp="$(cygpath -u "${USERPROFILE}" 2> "/dev/null" || printf '%s' "${USERPROFILE}")"
	if [ -x "/c/Windows/System32/OpenSSH/ssh.exe" ]; then
		for _qwk in "${_qwp}/.ssh/id_ed25519" "${_qwp}/.ssh/id_ecdsa" "${_qwp}/.ssh/id_rsa"; do
			[ -f "${_qwk}" ] && { _qwwk="$(cygpath -m "${_qwk}" 2> "/dev/null" || printf '%s' "${_qwk}")"; printf '%s' "-i ${_qwwk} -o IdentitiesOnly=yes"; return 0; }
		done
	fi
}

_wait_qemu_ssh() {
	_w_user="$1"; _w_port="$2"; _w_max="${3:-64}"; _w=0
	_w_ssh="$(_qemu_ssh_bin)"
	_w_id="$(_qemu_ssh_id_opt)"
	while [ "${_w}" -lt "${_w_max}" ]; do
		# shellcheck disable=SC2086
		if "${_w_ssh}" -p "${_w_port}" ${_w_id} -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_w_user}@127.0.0.1" true > "/dev/null" 2>&1; then return 0; fi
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
			cp "${_img_path}" "${_vm_dir}/disk0.qcow2"; qemu-img resize "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "" "" "${_vm_dir}/cidata.iso"
			_launch_qemu "${_guest_id}"
			_wait_qemu_ssh "${_vm_user}" "${_port}" 64 || _ui_warn "SSH de '${_vm_name}' (127.0.0.1:${_port}) não respondeu no tempo limite."
			rm -f "${_vm_dir}/cidata.iso" 2> "/dev/null" || true
		elif [ "${_guest_id}" = "nb" ]; then
			qemu-img convert -f raw -O qcow2 "${_img_path}" "${_vm_dir}/disk0.qcow2"; qemu-img resize "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_launch_qemu "${_guest_id}"
			_nb_prov="${_setup_root}/common/vm/netbsd-provision.py"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_py_nb="$(command -v python3 2> "/dev/null" || command -v python 2> "/dev/null" || echo "python3")"
			if _is_win_host; then
				_nb_dev="tcp:127.0.0.1:$((_port + 2000))"
			else
				_nb_dev="unix:${_vm_dir}/console.sock"
			fi
			if [ -f "${_nb_prov}" ] && [ -n "${_pubkey}" ]; then
				_ui_sub "Provisionando NetBSD via console serial QEMU (${_nb_dev})..."
				if "${_py_nb}" -B "${_nb_prov}" "${_nb_dev}" "${_vm_name}" "${_vm_user}" "${_pubkey}" "dhcp" "" 480; then
					_wait_qemu_ssh "${_vm_user}" "${_port}" 64 || _ui_warn "SSH de '${_vm_name}' (127.0.0.1:${_port}) não respondeu no tempo limite."
				else
					_ui_warn "Provisionamento serial do NetBSD não concluiu automaticamente; use 'console' se necessário."
				fi
			fi
		elif [ "${_guest_id}" = "wn" ]; then
			qemu-img create -f qcow2 "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_virtio_iso="${VM_VIRTIO_ISO:-}"; _bios_args=""; _cd_virtio=""
			_vm_build_windows_unattend_iso "${_vm_name}" "${_vm_user}" "" "" "${_vm_dir}/autounattend.iso"
			_qbin="$(_qemu_bin)"; _accel="$(_qemu_accel)" || exit 1
			case "${_accel}" in whpx*|tcg) _cpu="max" ;; *) _cpu="host" ;; esac
			_mach="q35"; [ "${_arch}" = "arm64" ] && _mach="virt"
			_ucode="$(_find_uefi_code || true)"; [ -n "${_ucode}" ] && _bios_args="-bios ${_ucode}"
			[ -n "${_virtio_iso}" ] && _cd_virtio="-drive file=${_virtio_iso},media=cdrom,readonly=on"
			# shellcheck disable=SC2086
			"${_qbin}" -machine "${_mach},accel=${_accel}" -cpu "${_cpu}" -smp "${_cfg_cpus:-${_cpus}}" -m "${_cfg_ram:-${_ram}}" ${_bios_args} \
				-drive "file=${_vm_dir}/disk0.qcow2,format=qcow2,if=virtio" -drive "file=${_img_path},media=cdrom,readonly=on" \
				${_cd_virtio} -drive "file=${_vm_dir}/autounattend.iso,media=cdrom,readonly=on" \
				-netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${_port}-:22" -device "virtio-net-pci,netdev=net0" \
				-display none -serial "unix:${_vm_dir}/console.sock,server=on,wait=off" -pidfile "${_vm_dir}/qemu.pid" -daemonize
			_ui_sub "Windows unattended em instalação via QEMU (127.0.0.1:${_port})..."
		else
			qemu-img create -f qcow2 "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_pxe_dir="$(mktemp -d)"
			_ob_install_ok=0
			trap '[ "${_ob_install_ok:-0}" = "0" ] && [ -s "${_pxe_dir}/http.log" ] && tail -n 16 "${_pxe_dir}/http.log" >&2 || true; _ob_pxe_server_stop' EXIT INT TERM
			_ob_prepare_pxe_dir "${_pxe_dir}" "${_img_path}" "${_vm_name}" "${_vm_user}" "${_pubkey}" "" "" "dhcp"
			_OB_PXE_DIR="${_pxe_dir}"
			_py_http="$(command -v python3 2> "/dev/null" || command -v python 2> "/dev/null" || echo "python3")"
			${ELEVATE:-} "${_py_http}" -B -c "import os,runpy,sys; open(sys.argv[1],'w').write(str(os.getpid())+'\n'); sys.argv=['http.server','80','--bind','127.0.0.1','--directory',sys.argv[2]]; runpy.run_module('http.server',run_name='__main__')" \
				"$(_win_path "${_pxe_dir}/http.pid")" "$(_win_path "${_pxe_dir}/http")" > "${_pxe_dir}/http.log" 2>&1 &
			_OB_HTTP_PID=$!
			sleep 1
			_ob_hpid="$(cat "${_pxe_dir}/http.pid" 2> "/dev/null" || true)"
			_is_pid_running "${_ob_hpid}" || { _ui_err "Servidor HTTP do OpenBSD falhou em 127.0.0.1:80."; exit 1; }
			_launch_qemu "${_guest_id}" ",tftp=$(_win_path "${_pxe_dir}/tftp"),bootfile=auto_install"
			_ui_sub "OpenBSD autoinstall(8) em andamento via QEMU TFTP + HTTP (zero PTY)..."
			if ! _wait_qemu_ssh "root" "${_port}" 256; then
				_ui_err "OpenBSD autoinstall(8) não concluiu via SSH em 127.0.0.1:${_port}."
				exit 1
			fi
			_ob_install_ok=1; _ob_pxe_server_stop; trap - EXIT INT TERM
			_vm_postboot_openbsd "${_vm_user}" "127.0.0.1" "${_port}" || true
		fi
		_ui_ok "VM '${_vm_name}' provisionada via QEMU (127.0.0.1:${_port})!" ;;
	start)   _is_running || _launch_qemu "${1:-lx}" ;;
	ensure)
		_read_cfg "${1:-lx}"
		_is_running || _launch_qemu "${_cfg_guest}"
		_w=0
		while [ "${_w}" -lt 32 ]; do
			_tcp_port_open "${_cfg_port}" && exit 0
			_is_running || { _ui_err "QEMU '${_vm_name}' parou durante ensure."; exit 1; }
			sleep 1; _w=$((_w + 1))
		done
		_ui_err "QEMU '${_vm_name}' não abriu SSH em 127.0.0.1:${_cfg_port} após 32s."; exit 1
		;;
	stop)
		if _is_running; then
			_pid="$(cat "${_vm_dir}/qemu.pid" 2> "/dev/null" || true)"
			_kill_pid "${_pid}"
		fi
		rm -f "${_vm_dir}/qemu.pid"
		;;
	restart) "$0" stop "${_vm_name}"; sleep 1; "$0" start "${_vm_name}" "${1:-lx}" ;;
	status)  if _is_running; then _ui_ok "${_vm_name}: running (PID $(cat "${_vm_dir}/qemu.pid"))"; else _ui_info "${_vm_name}: stopped"; fi ;;
	console)
		if [ -f "${_vm_dir}/serial.port" ]; then
			_sp="$(cat "${_vm_dir}/serial.port" 2> "/dev/null" || true)"
			[ -n "${_sp}" ] || { _ui_err "Porta serial ausente para '${_vm_name}'."; exit 1; }
			socat -,raw,echo=0 "TCP:127.0.0.1:${_sp}"
		else
			[ -S "${_vm_dir}/console.sock" ] || { _ui_err "Socket serial ausente para '${_vm_name}'."; exit 1; }
			socat -,raw,echo=0 "UNIX-CONNECT:${_vm_dir}/console.sock"
		fi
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
