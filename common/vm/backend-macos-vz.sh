#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: macOS Native Virtualization.framework (lume / tart)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"

_vm_require_bare_metal "macos-vz" || exit 1

_action="${1:-}"
_vm_name="${2:-}"
[ "$#" -ge 2 ] && shift 2 || { _ui_err "Uso: backend-macos-vz.sh <create|start|stop|restart|status|ensure|ip|console|destroy> <nome> [args...]"; exit 1; }

_vz_tool() {
	if command -v lume > "/dev/null" 2>&1; then
		echo "lume"
	elif command -v tart > "/dev/null" 2>&1; then
		echo "tart"
	else
		return 1
	fi
}

_vz_ensure_tool() {
	_t="$(_vz_tool || true)"
	if [ -n "${_t}" ]; then
		printf '%s\n' "${_t}"
		return 0
	fi
	if command -v brew > "/dev/null" 2>&1; then
		_ui_step "Instalando 'lume' (Virtualization.framework) via Homebrew..."
		brew install trycua/lume/lume > "/dev/null" 2>&1 || brew install cirruslabs/cli/tart > "/dev/null" 2>&1 || true
		_t="$(_vz_tool || true)"
		if [ -n "${_t}" ]; then
			printf '%s\n' "${_t}"
			return 0
		fi
	fi
	_ui_err "Instale 'lume' (brew install trycua/lume/lume) ou 'tart' para gerenciar VMs macOS nativas."
	return 1
}

_vz_ip() {
	_t="$(_vz_tool || true)"
	case "${_t}" in
		lume) lume get "${_vm_name}" 2> "/dev/null" | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -n 1 || true ;;
		tart) tart ip "${_vm_name}" 2> "/dev/null" | head -n 1 || true ;;
	esac
}

case "${_action}" in
	create)
		_vm_user="${1:-$(_vm_default_user mx)}"
		_ram="${2:-4G}"
		_cpus="${3:-4}"
		_disk="${4:-40G}"
		_t="$(_vz_ensure_tool)"
		_ui_step "Criando VM macOS '${_vm_name}' via ${_t} (Virtualization.framework, IPSW automático)..."
		if [ "${_t}" = "lume" ]; then
			_ram_num="${_ram%G}"; _ram_num="${_ram_num%g}"; _ram_num="${_ram_num%B}"
			_disk_num="${_disk%G}"; _disk_num="${_disk_num%g}"; _disk_num="${_disk_num%B}"
			lume create "${_vm_name}" --os macos --ipsw latest --cpu "${_cpus}" --memory "${_ram_num}GB" --disk-size "${_disk_num}GB"
			if [ "${VM_GUI:-0}" = "1" ]; then lume run "${_vm_name}" > "/dev/null" 2>&1 & else lume run "${_vm_name}" --no-display > "/dev/null" 2>&1 & fi
		else
			tart create --from-ipsw=latest "${_vm_name}"
			tart set "${_vm_name}" --cpu "${_cpus}" --memory "$((${_ram%[Gg]*} * 1024))"
			if [ "${VM_GUI:-0}" = "1" ]; then tart run "${_vm_name}" > "/dev/null" 2>&1 & else tart run --no-graphics "${_vm_name}" > "/dev/null" 2>&1 & fi
		fi
		_w=0
		_ip=""
		while [ "${_w}" -lt 60 ]; do
			_ip="$(_vz_ip)"
			[ -n "${_ip}" ] && break
			sleep 2
			_w=$((_w + 1))
		done
		_ui_ok "VM macOS '${_vm_name}' iniciada (${_ip:-aguardando DHCP})!"
		;;
	start)
		_t="$(_vz_ensure_tool)"
		if [ "${_t}" = "lume" ]; then
			if [ "${VM_GUI:-0}" = "1" ]; then lume run "${_vm_name}" > "/dev/null" 2>&1 & else lume run "${_vm_name}" --no-display > "/dev/null" 2>&1 & fi
		else
			if [ "${VM_GUI:-0}" = "1" ]; then tart run "${_vm_name}" > "/dev/null" 2>&1 & else tart run --no-graphics "${_vm_name}" > "/dev/null" 2>&1 & fi
		fi
		;;
	ensure)
		_ip="$(_vz_ip)"
		[ -n "${_ip}" ] && exit 0
		"$0" start "${_vm_name}"
		_w=0
		while [ "${_w}" -lt 30 ]; do
			_ip="$(_vz_ip)"
			[ -n "${_ip}" ] && exit 0
			sleep 2
			_w=$((_w + 1))
		done
		;;
	stop)
		_t="$(_vz_ensure_tool)"
		if [ "${_t}" = "lume" ]; then lume stop "${_vm_name}"; else tart stop "${_vm_name}"; fi
		;;
	restart)
		"$0" stop "${_vm_name}" 2> "/dev/null" || true
		sleep 1
		"$0" start "${_vm_name}"
		;;
	status)
		_t="$(_vz_ensure_tool)"
		if [ "${_t}" = "lume" ]; then lume get "${_vm_name}" 2> "/dev/null" || lume ls; else tart get "${_vm_name}" 2> "/dev/null" || tart list; fi
		;;
	ip)
		_vz_ip
		;;
	console)
		_t="$(_vz_ensure_tool)"
		if [ "${_t}" = "lume" ]; then lume run "${_vm_name}"; else tart run "${_vm_name}"; fi
		;;
	destroy)
		_force=0
		[ "${1:-}" = "--force" ] || [ "${1:-}" = "-f" ] && _force=1
		if [ "${_force}" -eq 0 ]; then
			printf "Remover VM macOS '%s'? [s/N]: " "${_vm_name}"
			read -r _ans || _ans="n"
			case "${_ans}" in s|S|y|Y) ;; *) _ui_info "Cancelado."; exit 0 ;; esac
		fi
		_t="$(_vz_ensure_tool)"
		if [ "${_t}" = "lume" ]; then
			lume stop "${_vm_name}" 2> "/dev/null" || true
			lume delete "${_vm_name}" --force
		else
			tart stop "${_vm_name}" 2> "/dev/null" || true
			tart delete "${_vm_name}"
		fi
		_vm_state_delete "${_vm_name}"
		_ui_ok "VM macOS '${_vm_name}' removida sem vestígios!"
		;;
	*)
		_ui_err "Ação desconhecida: ${_action}"
		exit 1
		;;
esac
