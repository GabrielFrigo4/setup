#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Google Antigravity Remote Control (systemd --user)
# ----------------------------------------------------------------
set -eu

_script_dir="$(cd "$(dirname "$0")" && pwd)"
_setup_root="$(cd "${_script_dir}/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_remote_name="${ANTIGRAVITY_REMOTE_NAME:-Fedora}"
_target_user="${USER:-$(id -un)}"
_cfg_helper="${_script_dir}/antigravity-remote-cfg.py"
_cfg_dir="${HOME}/.gemini/config"
_cfg_file="${_cfg_dir}/config.json"
_cli_dir="${HOME}/.gemini/antigravity-cli"
_unit_dir="${XDG_CONFIG_HOME:-${HOME}/.config}/systemd/user"
_unit_name="antigravity-cli-daemon.service"
_unit_file="${_unit_dir}/${_unit_name}"
_work_dir="${HOME}/Workspace"
_autostart_dir="${XDG_CONFIG_HOME:-${HOME}/.config}/autostart"
_dry_run="${SETUP_DRY_RUN:-0}"

_resolve_agy() {
	if command -v agy > "/dev/null" 2>&1; then
		command -v agy
		return 0
	fi
	for _cand in "${HOME}/.local/bin/agy" "/usr/local/bin/agy" "/usr/bin/agy"; do
		if [ -x "${_cand}" ]; then
			printf '%s\n' "${_cand}"
			return 0
		fi
	done
	return 1
}

_ui_step "Configurando Antigravity Remote Control (${_remote_name})..."

if [ "${_dry_run}" = "1" ]; then
	_resolve_agy > "/dev/null" 2>&1 || _ui_info "[DRY-RUN] Binário 'agy' ausente; seria exigido via tools/antigravity.sh."
	command -v systemctl > "/dev/null" 2>&1 || _ui_info "[DRY-RUN] systemd ('systemctl') ausente neste host."
	_ui_info "[DRY-RUN] Definiria cliRemoteControlHostname='${_remote_name}' em ${_cfg_file}."
	_ui_ok "[DRY-RUN] Daemon '${_unit_name}' pronto para '${_remote_name}'."
	exit 0
fi

_agy_bin="$(_resolve_agy)" || { _ui_err "Binário 'agy' não encontrado. Instale via tools/antigravity.sh."; exit 1; }
command -v systemctl > "/dev/null" 2>&1 || { _ui_err "systemd ('systemctl') indisponível neste host."; exit 1; }
command -v python3 > "/dev/null" 2>&1 || { _ui_err "Python 3 necessário para atualizar ${_cfg_file}."; exit 1; }

_config_changed="0"
mkdir -p "${_cfg_dir}" "${_cli_dir}" "${_work_dir}"
chmod 0700 "${_cfg_dir}" "${_cli_dir}"

if [ "$(python3 -B "${_cfg_helper}" hostname "${_cfg_file}" "${_remote_name}")" = "1" ]; then
	_config_changed="1"
	_ui_ok "Hostname remoto definido: ${_remote_name} (${_cfg_file})."
else
	_ui_ok "Hostname remoto já configurado: ${_remote_name}."
fi

_tok_file="${_cli_dir}/antigravity-oauth-token"
if [ ! -s "${_tok_file}" ] && command -v secret-tool > "/dev/null" 2>&1; then
	_tok_res="$(python3 -B "${_cfg_helper}" token "${_tok_file}")"
	case "${_tok_res}" in
		synced) _config_changed="1"; _ui_ok "Token OAuth sincronizado para modo headless (0600)." ;;
		invalid) _ui_warn "Payload do keyring em formato inesperado; token não exportado." ;;
		*) _ui_warn "Token ausente no keyring; execute 'agy login' antes de subir o daemon." ;;
	esac
elif [ -s "${_tok_file}" ]; then
	chmod 0600 "${_tok_file}"
	_ui_ok "Token OAuth headless presente (0600)."
fi

for _desk in "${_autostart_dir}"/antigravity*.desktop; do
	[ -e "${_desk}" ] || continue
	if ! grep -q '^Hidden=true$' "${_desk}" 2> "/dev/null"; then
		_ui_warn "Desativando autostart duplicado do App: ${_desk}"
		printf '\nHidden=true\n' >> "${_desk}"
	fi
done

if pgrep -f 'Antigravity\.AppImage' > "/dev/null" 2>&1; then
	_ui_warn "Antigravity App ativo; feche-o para evitar sessão remota duplicada."
fi

if [ "$(python3 -B "${_cfg_helper}" trust "${_cli_dir}/settings.json" "${_work_dir}")" = "1" ]; then
	_config_changed="1"
	_ui_ok "Workspace confiável registrado: ${_work_dir} (${_cli_dir}/settings.json)."
fi

mkdir -p "${_unit_dir}"
_unit_path_env="${HOME}/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
_unit_tmp="${_unit_file}.tmp.$$"
trap 'rm -f "${_unit_tmp}"' EXIT HUP INT TERM
cat > "${_unit_tmp}" << EOF
[Unit]
Description=Google Antigravity CLI Remote Control Daemon (${_remote_name})
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=%h/Workspace
ExecStart=${_agy_bin} remote-control serve
Restart=always
RestartSec=10
Environment=HOME=${HOME}
Environment=PATH=${_unit_path_env}

[Install]
WantedBy=default.target
EOF
chmod 0644 "${_unit_tmp}"

_unit_changed="0"
if [ ! -f "${_unit_file}" ] || ! cmp -s "${_unit_tmp}" "${_unit_file}"; then
	mv -f "${_unit_tmp}" "${_unit_file}"
	_unit_changed="1"
	_ui_ok "Unit systemd atualizada: ${_unit_file}"
else
	rm -f "${_unit_tmp}"
	_ui_ok "Unit systemd já está atualizada: ${_unit_file}"
fi
trap - EXIT HUP INT TERM

if command -v loginctl > "/dev/null" 2>&1; then
	_linger="$(loginctl show-user "${_target_user}" -p Linger --value 2> "/dev/null" || printf 'no')"
	if [ "${_linger}" != "yes" ]; then
		loginctl enable-linger "${_target_user}" 2> "/dev/null" || ${ELEVATE} loginctl enable-linger "${_target_user}"
		_ui_ok "Linger habilitado para ${_target_user}."
	else
		_ui_ok "Linger já habilitado para ${_target_user}."
	fi
fi

systemctl --user daemon-reload
systemctl --user enable "${_unit_name}" > "/dev/null" 2>&1
if [ "${_unit_changed}" = "1" ] || [ "${_config_changed}" = "1" ]; then
	systemctl --user restart "${_unit_name}"
else
	systemctl --user start "${_unit_name}"
fi

_ui_ok "Daemon '${_unit_name}' ativo para '${_remote_name}'."
