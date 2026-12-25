#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Optional AI Agents Dispatcher (Host, VM & Jail)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/detect.sh"

_agents_spec="${1:-antigravity}"
[ "${_agents_spec}" = "all" ] && _agents_spec="antigravity"

_dispatch_antigravity() {
	case "${DETECTED_OS}" in
		freebsd)
			_rc_script="${_setup_root}/freebsd/common/tools/antigravity-remote.sh"
			if [ -f "${_rc_script}" ]; then
				sh "${_rc_script}"
			else
				_ui_warn "Receita FreeBSD ausente: ${_rc_script}"
			fi
			;;
		linux)
			_lx_script="${_setup_root}/linux/common/tools/antigravity-remote.sh"
			if [ -f "${_lx_script}" ]; then
				sh "${_lx_script}"
			else
				_ui_warn "Receita Linux ausente: ${_lx_script}"
			fi
			;;
		windows)
			_wn_script="${_setup_root}/windows/native/antigravity-remote.ps1"
			if [ ! -f "${_wn_script}" ]; then
				_ui_warn "Receita Windows ausente: ${_wn_script}"
			elif ! command -v pwsh > "/dev/null" 2>&1; then
				_ui_warn "pwsh ausente no PATH; execute ${_wn_script} no PowerShell do Windows."
			else
				pwsh -NoProfile -ExecutionPolicy Bypass -File "${_wn_script}"
			fi
			;;
		*)
			_ui_info "Antigravity Remote Control sem receita nativa para '${DETECTED_OS}'."
			;;
	esac
}

_old_ifs="${IFS}"
IFS=','
for _ag in ${_agents_spec}; do
	IFS="${_old_ifs}"
	case "${_ag}" in
		""|none) continue ;;
		antigravity|ag) _dispatch_antigravity ;;
		*) _ui_warn "Agente desconhecido ignorado: '${_ag}'." ;;
	esac
done
IFS="${_old_ifs}"
