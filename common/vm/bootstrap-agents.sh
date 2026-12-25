#!/usr/bin/env sh
# ----------------------------------------------------------------
# Helper: Opt-In Agents Provisioning & Credential Copy (0600)
# ----------------------------------------------------------------
set -eu

_vm_bootstrap_agents() {
	_ba_spec="${1:-}"
	[ -n "${_ba_spec}" ] && [ "${_ba_spec}" != "none" ] || return 0

	_ba_host_home="${HOST_HOME:-${HOME:-}}"
	_ba_tok="${_ba_host_home}/.gemini/antigravity-cli/antigravity-oauth-token"
	_ba_cfg="${_ba_host_home}/.gemini/config/config.json"

	if [ -f "${_ba_tok}" ]; then
		_ui_sub "Propagando credencial Antigravity OAuth (0700/0600, sem log)..."
		${_ssh_base} "${_vm_user}@${_vm_ip}" /bin/sh -c 'set -eu; umask 077; _d="${HOME}/.gemini/antigravity-cli"; mkdir -p "${_d}"; chmod 0700 "${HOME}/.gemini" "${_d}"; cat > "${_d}/antigravity-oauth-token"; chmod 0600 "${_d}/antigravity-oauth-token"' < "${_ba_tok}"
	fi
	if [ -f "${_ba_cfg}" ]; then
		${_ssh_base} "${_vm_user}@${_vm_ip}" /bin/sh -c 'set -eu; umask 077; _d="${HOME}/.gemini/config"; mkdir -p "${_d}"; chmod 0700 "${HOME}/.gemini" "${_d}"; [ -f "${_d}/config.json" ] || { cat > "${_d}/config.json"; chmod 0600 "${_d}/config.json"; }' < "${_ba_cfg}"
	fi

	_ui_sub "Aplicando camada Agents (${_ba_spec}) em ${_vm_user}@${_vm_ip}..."
	${_ssh_base} "${_vm_user}@${_vm_ip}" /bin/sh -s -- "${_ba_spec}" << 'AGEOF'
set -eu
export PATH="/usr/pkg/bin:/usr/pkg/sbin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/sbin:${PATH}"
_p_ag="$1"
_stp_dir=""; [ -f "/usr/local/share/setup/setup.sh" ] && _stp_dir="/usr/local/share/setup" || { [ -f "${HOME}/.local/share/setup/setup.sh" ] && _stp_dir="${HOME}/.local/share/setup"; }
[ -n "${_stp_dir}" ] && [ -f "${_stp_dir}/common/ai/agents.sh" ] && sh "${_stp_dir}/common/ai/agents.sh" "${_p_ag}" || true
AGEOF
}
