#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: Atomic 1-to-1 ZFS Boot Environment Restore Point
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/detect.sh"

_be_supported() {
	[ "${DETECTED_OS:-}" = "freebsd" ] || return 1
	[ "${DETECTED_VIRT_ENV:-}" = "bare-metal" ] || return 1
	command -v bectl > "/dev/null" 2>&1 || return 1
	command -v zfs > "/dev/null" 2>&1 || return 1
	case "$(zfs list -H -o name / 2> "/dev/null" || true)" in
		*/ROOT/*) return 0 ;;
	esac
	return 1
}

_be_valid_slot() {
	case "${1:-}" in
		system|agent) return 0 ;;
		*) _ui_err "Slot inválido '${1:-}' (use 'system' ou 'agent')."; return 1 ;;
	esac
}

_be_prune_slot() {
	_p_slot="$1"; _p_keep="${2:-}"
	{ ${ELEVATE} bectl list -H 2> "/dev/null" || bectl list -H 2> "/dev/null" || true; } | while IFS="$(printf '\t')" read -r _name _active _rest; do
		case "${_name}" in
			"env-auto-${_p_slot}-"*)
				[ -n "${_p_keep}" ] && [ "${_name}" = "${_p_keep}" ] && continue
				case "${_active}" in
					*N*|*R*)
						_ui_warn "BE anterior '${_name}' (${_active}) está ativo/bootado e foi preservado."
						;;
					*)
						${ELEVATE} bectl destroy -o "${_name}" > "/dev/null" 2>&1 || true
						;;
				esac
				;;
		esac
	done
}

_be_checkpoint() {
	_slot="${1:-agent}"
	_be_valid_slot "${_slot}" || return 1
	_be_supported || return 0
	_new="env-auto-${_slot}-$(date +%Y%m%d-%H%M%S)"
	if { ${ELEVATE} bectl list -H 2> "/dev/null" || true; } | awk -v n="${_new}" '$1 == n { f=1 } END { exit !f }'; then
		sleep 1
		_new="env-auto-${_slot}-$(date +%Y%m%d-%H%M%S)"
	fi
	_ui_step "Criando ponto de restauração ZFS (${_new})..."
	${ELEVATE} bectl create "${_new}" || { _ui_err "Falha ao criar BE '${_new}'; ponto anterior preservado."; return 1; }
	_be_prune_slot "${_slot}" "${_new}"
	_ui_ok "Ponto de restauração ativo (1-para-1): ${_new}"
}

_action="${1:-checkpoint}"
[ "$#" -ge 1 ] && shift 1 || true

case "${_action}" in
	-h|--help|help)
		cat <<- 'EOF'
			Uso: restore.sh <checkpoint|status|clean> [system|agent]
			  checkpoint [slot]  Cria BE rotativo 1-para-1 (env-auto-<slot>-<timestamp>)
			  status, list       Exibe BEs automáticos e ativo
			  clean [slot]       Remove BEs automáticos inativos
		EOF
		;;
	checkpoint|save)
		_be_checkpoint "${1:-agent}"
		;;
	system|agent)
		_be_checkpoint "${_action}"
		;;
	status|list)
		_be_supported || { _ui_info "ZFS/bectl indisponível neste ambiente."; exit 0; }
		{ ${ELEVATE} bectl list 2> "/dev/null" || bectl list 2> "/dev/null" || true; }
		;;
	clean)
		_be_supported || exit 0
		if [ -n "${1:-}" ]; then
			_be_valid_slot "$1" || exit 1
			_be_prune_slot "$1" ""
		else
			{ ${ELEVATE} bectl list -H 2> "/dev/null" || bectl list -H 2> "/dev/null" || true; } | while IFS="$(printf '\t')" read -r _name _active _rest; do
				case "${_active}" in
					*N*|*R*) _ui_warn "BE '${_name}' (${_active}) está ativo/agendado e foi preservado." ;;
					*) _ui_sub "Removendo BE '${_name}'..."; ${ELEVATE} bectl destroy -o "${_name}" > "/dev/null" 2>&1 || true ;;
				esac
			done
		fi
		_ui_ok "Limpeza de BEs inativos concluída (apenas N/R preservados)!"
		;;
	*)
		_ui_err "Ação desconhecida: ${_action} (use checkpoint, status ou clean)."
		exit 1
		;;
esac
