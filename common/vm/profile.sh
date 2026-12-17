#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Unified Guest Provisioning Profile Resolver
# ----------------------------------------------------------------
set -eu

_prov_vm_dir() {
	for _p_cand in \
		"${_setup_root:-}/common/vm" \
		"${_sd:-}/common/vm" \
		"${SETUP_DIR:-}/common/vm" \
		"${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm" \
		"/usr/local/share/setup/common/vm"; do
		if [ -d "${_p_cand}/_vm" ]; then
			printf '%s\n' "${_p_cand}"
			return 0
		fi
	done
	return 1
}

_prov_py_ok() {
	[ -n "${1:-}" ] && [ -x "${1:-}" ] && "$1" -B -c "import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)" > "/dev/null" 2>&1
}

_prov_find_python3() {
	_pc="$(command -v python3 2> "/dev/null" || true)"
	if _prov_py_ok "${_pc}"; then
		printf '%s\n' "${_pc}"
		return 0
	fi
	if [ "$(uname -s 2> "/dev/null" || true)" = "Darwin" ]; then
		_pb=""
		command -v brew > "/dev/null" 2>&1 && _pb="$(brew --prefix 2> "/dev/null" || true)"
		for _pc in \
			"${_pb:+${_pb}/bin/python3}" \
			"${_pb:+${_pb}/opt/python/libexec/bin/python3}" \
			"/opt/homebrew/bin/python3" \
			"/opt/homebrew/opt/python/libexec/bin/python3" \
			"/usr/local/bin/python3" \
			"/usr/local/opt/python/libexec/bin/python3"; do
			if _prov_py_ok "${_pc}"; then
				printf '%s\n' "${_pc}"
				return 0
			fi
		done
	fi
	return 1
}

_prov_py() {
	_p_dir="$(_prov_vm_dir)" || { _ui_err "Pacote _vm não encontrado em common/vm."; return 1; }
	_p_py="$(_prov_find_python3 || true)"
	if [ -z "${_p_py}" ]; then
		_pc="$(command -v python3 2> "/dev/null" || true)"
		_pv="ausente"
		[ -n "${_pc}" ] && _pv="$("${_pc}" -B -c "import sys; print('.'.join(map(str, sys.version_info[:3])))" 2> "/dev/null" || printf 'desconhecida')"
		_ui_err "python3 >= 3.11 requerido; encontrado ${_pv} (execute common/cli/python-runtime.sh)."
		return 1
	fi
	env \
		PYTHONPATH="${_p_dir}" \
		PYTHONDONTWRITEBYTECODE=1 \
		PYTHONUTF8=1 \
		PYTHONIOENCODING=utf-8 \
		PYTHON_LAZY_IMPORTS=all \
		_prov_preset="${_prov_preset:-env}" \
		_prov_explicit="${_prov_explicit:-0}" \
		_prov_shell="${_prov_shell:-1}" \
		_prov_profile="${_prov_profile:-1}" \
		_prov_setup_clone="${_prov_setup_clone:-1}" \
		_prov_setup_run="${_prov_setup_run:-}" \
		_prov_vault="${_prov_vault:-0}" \
		_prov_share="${_prov_share:--1}" \
		_prov_share_mode="${_prov_share_mode:-rw}" \
		_prov_share_dir="${_prov_share_dir:-}" \
		"${_p_py}" -B -m _vm.cli profile "$@"
}

_prov_eval() {
	_p_out=""
	_p_out="$(_prov_py "$@")" || return $?
	eval "${_p_out}"
}

_prov_reset()               { _prov_eval reset; }
_prov_valid_setup_profile() { _prov_py valid-setup "${1:-}"; }
_prov_apply_preset()        { _prov_eval apply-preset "${1:-}"; }
_prov_apply_with()          { _prov_eval apply-with "${1:-}"; }
_prov_apply_setup()         { _prov_eval apply-setup "${1:-}"; }
_prov_is_virgin()           { _prov_py is-virgin; }
_prov_layers_str()          { _prov_py layers "${1:-0}"; }
_prov_summary()             { _prov_py summary; }
_prov_to_boot_flags()       { _prov_py boot-flags; }
_prov_prompt_interactive()  { _prov_eval prompt "${1:-guest}"; }

_prov_consume_flag() {
	_p_rc=0
	_p_out=""
	_p_out="$(_prov_py consume-flag -- "$@")" || _p_rc=$?
	if [ "${_p_rc}" -eq 0 ]; then
		eval "${_p_out}"
		return 0
	fi
	if [ "${_p_rc}" -eq 2 ]; then
		exit 1
	fi
	_prov_shift=0
	return 1
}
