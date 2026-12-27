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
. "${_setup_root}/common/vm/qemu-helpers.sh"
. "${_setup_root}/common/vm/qemu-launch.sh"
. "${_setup_root}/common/vm/qemu-create.sh"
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
	_qb_base="qemu-system-x86_64"
	[ "${_arch}" = "arm64" ] && _qb_base="qemu-system-aarch64"
	_resolve_qemu_tool "${_qb_base}"
}

_qemu_accel() {
	_qbin_chk="$(_qemu_bin)"
	[ "${VM_ALLOW_TCG:-0}" = "1" ] && { _ui_warn "Executando QEMU em emulação por software TCG (opt-in explícito)." >&2; echo "tcg"; return 0; }
	case "${_os}" in
		macos)  echo "hvf" ;;
		netbsd) echo "nvmm" ;;
		linux)  echo "kvm" ;;
		windows)
			if "${_qbin_chk}" -accel help 2> "/dev/null" | grep -qi "whpx"; then
				echo "whpx"
				return 0
			fi
			if [ "${VM_ALLOW_TCG:-}" = "0" ]; then
				_ui_err "Aceleração WHPX indisponível no QEMU. Ative com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart (ou passe --tcg / VM_ALLOW_TCG=1)." >&2
				return 1
			fi
			_ui_warn "Aceleração WHPX indisponível no QEMU; aplicando fallback para '-accel tcg'. Ative WHPX com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart." >&2
			echo "tcg"
			return 0 ;;
		*) _ui_err "Nenhum acelerador de hardware suportado para '${_os}' (fallback silencioso para TCG desativado; passe --tcg ou VM_ALLOW_TCG=1)." >&2; return 1 ;;
	esac
}

_default_port() {
	case "${1:-lx}" in lx) echo "2222" ;; fb) echo "2223" ;; ob) echo "2224" ;; nb) echo "2225" ;; ix) echo "2226" ;; *) echo "2229" ;; esac
}

_read_cfg() {
	_cfg_conf_ssh=""
	_cfg_conf_ser=""
	_cfg_conf_iso=""
	if [ -f "${_vm_dir}/vm.conf" ]; then
		_cfg_conf_ssh="$(awk -F= '/^ssh_port=/{gsub(/["[:space:]]/,"",$2); print $2; exit}' "${_vm_dir}/vm.conf" 2> "/dev/null" || true)"
		_cfg_conf_ser="$(awk -F= '/^serial_port=/{gsub(/["[:space:]]/,"",$2); print $2; exit}' "${_vm_dir}/vm.conf" 2> "/dev/null" || true)"
		_cfg_conf_iso="$(awk -F= '/^install_iso=/{sub(/^install_iso=/,""); gsub(/^"|"$/,""); print; exit}' "${_vm_dir}/vm.conf" 2> "/dev/null" || true)"
	fi
	[ -f "${_vm_dir}/vm.env" ] && . "${_vm_dir}/vm.env"
	_cfg_guest="${VM_GUEST:-${1:-lx}}"
	_cfg_port="${VM_SSH_PORT:-${_cfg_conf_ssh:-$(_default_port "${_cfg_guest}")}}"
	_cfg_ser_port="${VM_SERIAL_PORT:-${_cfg_conf_ser:-$((_cfg_port + 2000))}}"
	_cfg_install_iso="${VM_INSTALL_ISO:-${_cfg_conf_iso:-}}"
	_cfg_ram="${VM_RAM:-2G}"; _cfg_cpus="${VM_CPUS:-2}"; _cfg_gui="${VM_GUI:-0}"
}

_is_running() {
	[ -f "${_vm_dir}/qemu.pid" ] || return 1
	_pid="$(cat "${_vm_dir}/qemu.pid" 2> "/dev/null" || true)"
	_is_pid_running "${_pid}"
}

_launch_qemu() {
	_read_cfg "${1:-lx}"
	_qbin="$(_qemu_bin)"
	[ -x "${_qbin}" ] || command -v "${_qbin}" > "/dev/null" 2>&1 || { _ui_err "${_qbin} não encontrado."; return 1; }
	_accel="$(_qemu_accel)" || return 1
	_LAST_ACCEL="${_accel}"
	_net_extra="${2:-}"
	if _launch_qemu_with_accel "${_accel}" "${_net_extra}"; then
		return 0
	fi
	if _is_win_host && [ "${_accel}" = "whpx" ]; then
		if [ "${VM_ALLOW_TCG:-}" = "0" ]; then
			[ -s "${_vm_dir}/qemu.log" ] && tail -n 20 "${_vm_dir}/qemu.log" >&2 || true
			_ui_err "WHPX falhou e TCG foi desabilitado (VM_ALLOW_TCG=0). Ative WHPX com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart."
			return 1
		fi
		_ui_warn "WHPX indisponível ou em conflito; aplicando fallback para '-accel tcg'. Ative WHPX com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart." >&2
		_LAST_ACCEL="tcg"
		if _launch_qemu_with_accel "tcg" "${_net_extra}"; then
			return 0
		fi
	fi
	[ -s "${_vm_dir}/qemu.log" ] && { _ui_warn "--- qemu.log (tail) ---"; tail -n 20 "${_vm_dir}/qemu.log" >&2 || true; }
	_ui_err "Falha ao iniciar QEMU '${_vm_name}' com accel=${_accel}."
	return 1
}

case "${_action}" in
	create)  _qemu_create_vm "$@" ;;
	start)   _is_running || _launch_qemu "${1:-lx}" ;;
	ensure)
		_read_cfg "${1:-lx}"
		_is_running || _launch_qemu "${_cfg_guest}"
		_w=0
		while [ "${_w}" -lt 32 ]; do
			_tcp_port_open "${_cfg_port}" && exit 0
			if ! _is_running; then
				[ -s "${_vm_dir}/qemu.log" ] && tail -n 20 "${_vm_dir}/qemu.log" >&2 || true
				_ui_err "QEMU '${_vm_name}' parou durante ensure."
				exit 1
			fi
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
		"$(_qemu_img_bin)" snapshot -c "${_snap}" "${_vm_dir}/disk0.qcow2"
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
