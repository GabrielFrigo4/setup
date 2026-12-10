#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Unified Guest Provisioning Profile Resolver
# ----------------------------------------------------------------
set -eu

_prov_reset() {
	_prov_preset="env"; _prov_explicit=0
	_prov_shell=1; _prov_profile=1; _prov_setup_clone=1; _prov_setup_run=""
	_prov_vault=0; _prov_share=-1; _prov_share_mode="rw"; _prov_share_dir=""
}

_prov_valid_setup_profile() {
	case "${1:-}" in
		base|shells|server|dev-host|desktop|dev|icpc|contest) return 0 ;;
		*) _ui_err "Perfil de setup inválido: '${1:-}' (use base, shells, server, dev-host, desktop, dev, icpc ou contest)."; return 1 ;;
	esac
}

_prov_apply_preset() {
	case "${1:-}" in
		virgin|bare|none)
			_prov_preset="virgin"; _prov_shell=0; _prov_profile=0; _prov_setup_clone=0; _prov_setup_run=""
			if [ "${_prov_share}" -eq -1 ]; then _prov_share=0; fi
			;;
		shell)
			_prov_preset="shell"; _prov_shell=1; _prov_profile=0; _prov_setup_clone=0; _prov_setup_run=""
			if [ "${_prov_share}" -eq -1 ]; then _prov_share=0; fi
			;;
		env)    _prov_preset="env"; _prov_shell=1; _prov_profile=1; _prov_setup_clone=1; _prov_setup_run="" ;;
		server) _prov_preset="server"; _prov_shell=1; _prov_profile=1; _prov_setup_clone=1; _prov_setup_run="server" ;;
		dev)     _prov_preset="dev"; _prov_shell=1; _prov_profile=1; _prov_setup_clone=1; _prov_setup_run="dev" ;;
		icpc|sbc) _prov_preset="icpc"; _prov_shell=1; _prov_profile=0; _prov_setup_clone=1; _prov_setup_run="icpc" ;;
		contest)  _prov_preset="contest"; _prov_shell=1; _prov_profile=0; _prov_setup_clone=1; _prov_setup_run="contest" ;;
		*)
			_ui_err "Perfil de provisionamento inválido: '${1:-}' (use virgin, shell, env, server, dev, icpc ou contest)."
			return 1
			;;
	esac
	return 0
}

_prov_apply_with() {
	_prov_preset="custom"; _prov_shell=0; _prov_profile=0; _prov_setup_clone=0
	_prov_setup_run=""; _prov_vault=0; _prov_share=0
	_old_ifs="${IFS}"; IFS=","; set -- ${1:-}; IFS="${_old_ifs}"
	for _tok in "$@"; do
		case "${_tok}" in
			"") ;;
			none|virgin)
				_prov_shell=0; _prov_profile=0; _prov_setup_clone=0
				_prov_setup_run=""; _prov_vault=0; _prov_share=0
				;;
			shell)     _prov_shell=1 ;;
			profile)   _prov_profile=1 ;;
			setup)     _prov_setup_clone=1 ;;
			setup:*)
				_sp="${_tok#setup:}"
				_prov_valid_setup_profile "${_sp}" || return 1
				_prov_setup_clone=1; _prov_setup_run="${_sp}"
				;;
			vault)     _prov_vault=1 ;;
			nfs|share) _prov_share=1 ;;
			all)
				_prov_shell=1; _prov_profile=1; _prov_setup_clone=1
				_prov_setup_run="dev"; _prov_vault=1; _prov_share=1
				;;
			*) _ui_err "Camada inválida em --with: '${_tok}'"; return 1 ;;
		esac
	done
	return 0
}

_prov_apply_setup() {
	_prov_valid_setup_profile "${1:-}" || return 1
	_prov_preset="setup:${1}"; _prov_shell=1; _prov_profile=1; _prov_setup_clone=1; _prov_setup_run="$1"
	return 0
}

_prov_is_virgin() {
	[ "${_prov_shell}" -eq 0 ] && [ "${_prov_profile}" -eq 0 ] &&
		[ "${_prov_setup_clone}" -eq 0 ] && [ "${_prov_vault}" -eq 0 ] && [ "${_prov_share}" -le 0 ]
}

_prov_layers_str() {
	_layers=""
	if [ "${_prov_shell}" -eq 1 ]; then _layers="shell"; fi
	if [ "${_prov_profile}" -eq 1 ]; then _layers="${_layers:+${_layers},}profile"; fi
	if [ "${_prov_setup_clone}" -eq 1 ]; then
		if [ -n "${_prov_setup_run}" ]; then
			_layers="${_layers:+${_layers},}setup:${_prov_setup_run}"
		else
			_layers="${_layers:+${_layers},}setup"
		fi
	fi
	if [ "${1:-0}" = "1" ] && [ "${_prov_vault}" -eq 1 ]; then _layers="${_layers:+${_layers},}vault"; fi
	if [ -z "${_layers}" ]; then _layers="none"; fi
	printf '%s\n' "${_layers}"
}

_prov_summary() {
	_layers="$(_prov_layers_str 0)"
	_vstr="no"; if [ "${_prov_vault}" -eq 1 ]; then _vstr="yes"; fi
	_sstr="auto"
	if [ "${_prov_share}" -eq 1 ]; then _sstr="yes"; fi
	if [ "${_prov_share}" -eq 0 ]; then _sstr="no"; fi
	printf '%s (%s) vault=%s share=%s\n' "${_prov_preset}" "${_layers}" "${_vstr}" "${_sstr}"
}

_prov_to_boot_flags() {
	_out="--with $(_prov_layers_str 1)"
	if [ "${_prov_share}" -eq 1 ]; then
		if [ "${_prov_share_mode:-rw}" = "ro" ]; then
			_out="${_out} --share-ro"
		else
			_out="${_out} --share"
		fi
		if [ -n "${_prov_share_dir:-}" ]; then _out="${_out} --share-dir ${_prov_share_dir}"; fi
	elif [ "${_prov_share}" -eq 0 ]; then
		_out="${_out} --no-share"
	fi
	printf '%s\n' "${_out}"
}

_prov_prompt_interactive() {
	if [ "${_prov_explicit}" -eq 1 ] || [ "${_prov_vault}" -eq 1 ]; then return 0; fi
	if ! { [ -t 0 ] && [ -t 1 ]; } && [ "${HYP_FORCE_INTERACTIVE:-0}" != "1" ]; then
		return 0
	fi
	printf 'Perfil (%s) [1:virgin 2:shell 3:env(padrão) 4:server 5:dev 6:icpc 7:contest]: ' "${1:-guest}"
	read -r _pchoice || _pchoice="3"
	case "${_pchoice}" in
		""|3|env)           _prov_apply_preset "env" ;;
		1|virgin|bare|none) _prov_apply_preset "virgin" ;;
		2|shell)            _prov_apply_preset "shell" ;;
		4|server)           _prov_apply_preset "server" ;;
		5|dev)              _prov_apply_preset "dev" ;;
		6|icpc|sbc)         _prov_apply_preset "icpc" ;;
		7|contest)          _prov_apply_preset "contest" ;;
		*) _ui_warn "Opção '${_pchoice}' inválida; usando padrão 'env'."; _prov_apply_preset "env" ;;
	esac
	if [ "${_prov_preset}" != "virgin" ]; then
		printf 'Incluir Vault privado? [s/N]: '
		read -r _vchoice || _vchoice="n"
		case "${_vchoice}" in s|S|y|Y) _prov_vault=1 ;; esac
	fi
	return 0
}

_prov_consume_flag() {
	_prov_shift=1
	case "${1:-}" in
		--virgin|--bare|--no-bootstrap) _prov_apply_preset "virgin"; _prov_explicit=1 ;;
		--shell)                        _prov_apply_preset "shell"; _prov_explicit=1 ;;
		--env)                          _prov_apply_preset "env"; _prov_explicit=1 ;;
		--server)                       _prov_apply_preset "server"; _prov_explicit=1 ;;
		--dev)                          _prov_apply_preset "dev"; _prov_explicit=1 ;;
		--icpc|--sbc)                   _prov_apply_preset "icpc"; _prov_explicit=1 ;;
		--contest)                      _prov_apply_preset "contest"; _prov_explicit=1 ;;
		--preset|--mode)                [ "$#" -ge 2 ] || exit 1; _prov_apply_preset "$2"; _prov_explicit=1; _prov_shift=2 ;;
		--preset=*|--mode=*)            _prov_apply_preset "${1#*=}"; _prov_explicit=1 ;;
		--setup)
			if [ "$#" -ge 2 ] && [ "${2#-}" = "$2" ]; then
				_prov_apply_setup "$2"; _prov_shift=2
			else
				_prov_apply_setup "server"
			fi
			_prov_explicit=1
			;;
		--setup=*)                      _prov_apply_setup "${1#*=}"; _prov_explicit=1 ;;
		--with)                         [ "$#" -ge 2 ] || exit 1; _prov_apply_with "$2"; _prov_explicit=1; _prov_shift=2 ;;
		--with=*)                       _prov_apply_with "${1#*=}"; _prov_explicit=1 ;;
		--vault)                        _prov_vault=1 ;;
		--nfs|--share|--share-ro)
			_prov_share=1
			_prov_share_mode="rw"
			if [ "$1" = "--share-ro" ]; then _prov_share_mode="ro"; fi
			if [ "$#" -ge 2 ] && [ "${2#-}" = "$2" ]; then
				_prov_share_dir="$(_vm_validate_share_dir "$2" "${_prov_share_mode}")" || exit 1
				_prov_shift=2
			fi
			;;
		--share-dir)
			[ "$#" -ge 2 ] || exit 1
			_prov_share_dir="$(_vm_validate_share_dir "$2" "${_prov_share_mode:-rw}")" || exit 1
			_prov_shift=2
			;;
		--no-nfs|--no-share)            _prov_share=0 ;;
		*)                              _prov_shift=0; return 1 ;;
	esac
	return 0
}
