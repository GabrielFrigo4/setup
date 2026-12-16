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

_prov_py() {
	_p_dir="$(_prov_vm_dir)" || { _ui_err "Pacote _vm não encontrado em common/vm."; return 1; }
	command -v python3 > "/dev/null" 2>&1 || { _ui_err "python3 ausente; execute common/cli/python-runtime.sh."; return 1; }
	env \
		PYTHONPATH="${_p_dir}" \
		PYTHONDONTWRITEBYTECODE=1 \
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
		python3 -B -m _vm.cli profile "$@"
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
