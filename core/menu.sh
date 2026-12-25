#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Setup Recipe Catalog & Aligned Interactive Grid Menu
# ----------------------------------------------------------------
set -eu

_is_valid_profile_token() {
	case "$1" in
		none|nenhuma|base|shells|server|desktop|dev|dev-host|icpc|contest|ai|agents|security|virtualization|workspace|host|doctor|fedora-desktop|arch-desktop|debian-desktop|freebsd-desktop|openbsd-desktop|netbsd-desktop|macos-desktop)
			return 0 ;;
		*) return 1 ;;
	esac
}

_validate_profile_spec() {
	_vps_old_ifs="${IFS}"
	IFS=','
	for _vps_tok in $1; do
		IFS="${_vps_old_ifs}"
		[ -n "${_vps_tok}" ] || continue
		_is_valid_profile_token "${_vps_tok}" || return 1
	done
	IFS="${_vps_old_ifs}"
	return 0
}

_resolve_interactive_choice() {
	_ric_virt="${DETECTED_VIRT_ENV:-bare-metal}"
	_ric_raw="$1"; _ric_out=""
	_ric_old_ifs="${IFS}"; IFS=','
	for _ric_tok in ${_ric_raw}; do
		IFS="${_ric_old_ifs}"
		_ric_tok="$(printf '%s' "${_ric_tok}" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
		[ -n "${_ric_tok}" ] || continue
		_ric_mapped=""
		if [ "${_ric_virt}" = "container" ]; then
			case "${_ric_tok}" in
				0|q|sair|none|nenhuma) _ric_mapped="none" ;;
				1|base) _ric_mapped="base" ;;
				2|server) _ric_mapped="server" ;;
				3|dev|dev-host) _ric_mapped="dev" ;;
				4|icpc) _ric_mapped="icpc" ;;
				5|contest) _ric_mapped="contest" ;;
				6|ai) _ric_mapped="ai" ;;
				agents) _ric_mapped="agents" ;;
				7|security) _ric_mapped="security" ;;
				8|workspace) _ric_mapped="workspace" ;;
				d|doctor) _ric_mapped="doctor" ;;
				shells) _ric_mapped="shells" ;;
				*) _ui_err "Opção inválida para container: '${_ric_tok}'"; return 1 ;;
			esac
		else
			case "${_ric_tok}" in
				0|q|sair|none|nenhuma) _ric_mapped="none" ;;
				1|base) _ric_mapped="base" ;;
				2|server) _ric_mapped="server" ;;
				3|desktop) _ric_mapped="desktop" ;;
				4|dev|dev-host) _ric_mapped="dev" ;;
				5|icpc) _ric_mapped="icpc" ;;
				6|contest) _ric_mapped="contest" ;;
				7|ai) _ric_mapped="ai" ;;
				agents) _ric_mapped="agents" ;;
				8|security) _ric_mapped="security" ;;
				9|workspace) _ric_mapped="workspace" ;;
				10|virtualization) _ric_mapped="virtualization" ;;
				11|host)
					if [ "${_ric_virt}" = "bare-metal" ]; then _ric_mapped="host"
					else _ui_err "Perfil 'host' disponível apenas em bare-metal."; return 1; fi ;;
				d|doctor) _ric_mapped="doctor" ;;
				shells) _ric_mapped="shells" ;;
				*) _ui_err "Opção inválida: '${_ric_tok}'"; return 1 ;;
			esac
		fi
		[ "${_ric_mapped}" = "none" ] && continue
		_ric_out="${_ric_out:+${_ric_out},}${_ric_mapped}"
	done
	IFS="${_ric_old_ifs}"
	printf '%s\n' "${_ric_out}"
}

_setup_prompt_recipe() {
	_virt_now="${DETECTED_VIRT_ENV:-bare-metal}"
	_ui_step "Selecione a receita de provisionamento (número, nome ou CSV ex: base,dev):"
	if [ "${_virt_now}" = "container" ]; then
		printf '    Base:        1) %-15s  2) %-15s\n' "base" "server" >&2
		printf '    Derivadas:   3) %-15s  4) %-15s  5) %-15s\n' "dev" "icpc" "contest" >&2
		printf '                 6) %-15s  7) %-15s  8) %-15s\n' "ai" "security" "workspace" >&2
		printf '    Utilitário:  d) %-15s  q) %-15s\n' "doctor" "sair" >&2
	elif [ "${_virt_now}" = "bare-metal" ]; then
		printf '    Base:        1) %-15s  2) %-15s  3) %-15s\n' "base" "server" "desktop" >&2
		printf '    Derivadas:   4) %-15s  5) %-15s  6) %-15s\n' "dev" "icpc" "contest" >&2
		printf '                 7) %-15s  8) %-15s  9) %-15s\n' "ai" "security" "workspace" >&2
		printf '                10) %-15s 11) %-15s\n' "virtualization" "host" >&2
		printf '    Utilitário:  d) %-15s  q) %-15s\n' "doctor" "sair" >&2
	else
		printf '    Base:        1) %-15s  2) %-15s  3) %-15s\n' "base" "server" "desktop" >&2
		printf '    Derivadas:   4) %-15s  5) %-15s  6) %-15s\n' "dev" "icpc" "contest" >&2
		printf '                 7) %-15s  8) %-15s  9) %-15s\n' "ai" "security" "workspace" >&2
		printf '                10) %-15s\n' "virtualization" >&2
		printf '    Utilitário:  d) %-15s  q) %-15s\n' "doctor" "sair" >&2
	fi
	_ui_prompt _choice "  ↳ Receita [q]: " "q" || _choice="q"
	_resolve_interactive_choice "${_choice}"
}
