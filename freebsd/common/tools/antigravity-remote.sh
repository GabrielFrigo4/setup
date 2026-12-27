#!/usr/bin/env sh
# ----------------------------------------------------------------
# Tool: Antigravity Remote Control (FreeBSD rc.d + daemon(8))
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ag_name="${ANTIGRAVITY_REMOTE_NAME:-FreeBSD}"
_ag_user="${ANTIGRAVITY_REMOTE_USER:-${SUDO_USER:-${DOAS_USER:-$(id -un)}}}"
_ag_home="${ANTIGRAVITY_REMOTE_HOME:-}"
if [ -z "${_ag_home}" ]; then
	if [ "${_ag_user}" = "root" ]; then
		_ag_home="/root"
	else
		_ag_home="$(pw usershow "${_ag_user}" 2> "/dev/null" | cut -d: -f9 || true)"
		[ -n "${_ag_home}" ] || _ag_home="/home/${_ag_user}"
	fi
fi
_ag_nice="${ANTIGRAVITY_NICE:-10}"
_ag_rc_file="/usr/local/etc/rc.d/antigravity_remote"
_ag_log_file="/var/log/antigravity_remote.log"
_ag_dry_run="${SETUP_DRY_RUN:-0}"

_ag_jailed=0
[ "$(sysctl -n security.jail.jailed 2> "/dev/null" || echo 0)" = "1" ] && _ag_jailed=1

if [ "$(uname -s 2> "/dev/null" || true)" = "FreeBSD" ] && [ "${_ag_jailed}" -eq 0 ]; then
	_ag_kver="$(uname -K 2> "/dev/null" || echo 0)"
	case "${_ag_kver}" in
		''|*[!0-9]*) _ag_kver=0 ;;
	esac
	if [ "${_ag_kver}" -ge 1500000 ] && [ "${_ag_kver}" -lt 1503000 ] && [ ! -f "/boot/modules/linux64.ko" ]; then
		_ui_warn "FreeBSD 15.x detectado sem /boot/modules/linux64.ko; aplique freebsd/hotfix/linux64-epoll-fix.sh para evitar loop epoll no fsnotify."
	fi
fi

if ! command -v agy > "/dev/null" 2>&1; then
	if [ "${_ag_dry_run}" = "1" ]; then
		_ui_info "[DRY-RUN] Instalaria antigravity-cli via pkg."
	elif command -v pkg > "/dev/null" 2>&1; then
		_ui_step "Instalando antigravity-cli..."
		${ELEVATE} pkg install -y antigravity-cli || _ui_warn "Pacote antigravity-cli indisponível via pkg; instale manualmente."
	else
		_ui_warn "agy e pkg não encontrados; ignorando instalação automática."
	fi
fi

_ag_cfg_dir="${_ag_home}/.gemini/config"
_ag_cfg_file="${_ag_cfg_dir}/config.json"

_configure_hostname() {
	if [ "${_ag_dry_run}" = "1" ]; then
		_ui_info "[DRY-RUN] Definiria cliRemoteControlHostname='${_ag_name}' em ${_ag_cfg_file}."
		return 0
	fi
	mkdir -p "${_ag_cfg_dir}"
	chmod 0700 "${_ag_cfg_dir}"
	if command -v python3 > "/dev/null" 2>&1; then
		PYTHONDONTWRITEBYTECODE=1 python3 -B - "${_ag_cfg_file}" "${_ag_name}" << 'PY'
import json, os, sys, tempfile
from pathlib import Path

cfg_path = Path(sys.argv[1])
name = sys.argv[2]
data = {}
if cfg_path.is_file():
    try:
        loaded = json.loads(cfg_path.read_text(encoding="utf-8"))
        if isinstance(loaded, dict):
            data = loaded
    except Exception:
        data = {}
settings = data.get("userSettings")
if not isinstance(settings, dict):
    settings = {}
settings["cliRemoteControlHostname"] = name
settings.pop("remoteControlHostname", None)
data["userSettings"] = settings
fd, tmp_path = tempfile.mkstemp(prefix=".ag.", suffix=".tmp", dir=str(cfg_path.parent))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    os.chmod(tmp_path, 0o600)
    os.replace(tmp_path, cfg_path)
except Exception:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
    raise
PY
	fi
	if [ "$(id -u)" -eq 0 ] && [ "${_ag_user}" != "root" ]; then
		chown -R "${_ag_user}" "${_ag_home}/.gemini" 2> "/dev/null" || true
	fi
}

_configure_cli_settings() {
	_ag_cli_dir="${_ag_home}/.gemini/antigravity-cli"
	_ag_cli_settings="${_ag_cli_dir}/settings.json"
	_ag_workdir="${_ag_home}/Workspace"
	if [ "${_ag_dry_run}" = "1" ]; then
		_ui_info "[DRY-RUN] Configuraria enableTerminalSandbox=false e trustedWorkspaces em ${_ag_cli_settings}."
		return 0
	fi
	mkdir -p "${_ag_cli_dir}"
	chmod 0700 "${_ag_cli_dir}"
	if command -v python3 > "/dev/null" 2>&1; then
		PYTHONDONTWRITEBYTECODE=1 python3 -B - "${_ag_cli_settings}" "${_ag_workdir}" << 'PY'
import json, os, sys, tempfile
from pathlib import Path

cfg_path = Path(sys.argv[1])
workdir = sys.argv[2]
data = {}
if cfg_path.is_file():
    try:
        loaded = json.loads(cfg_path.read_text(encoding="utf-8"))
        if isinstance(loaded, dict):
            data = loaded
    except Exception:
        data = {}
data["enableTerminalSandbox"] = False
if not data.get("agentMode") or data.get("agentMode") == "auto":
    data["agentMode"] = "accept-edits"
if not data.get("toolPermission") or data.get("toolPermission") == "proceed-in-sandbox":
    data["toolPermission"] = "request-review"
trusted = data.get("trustedWorkspaces")
if not isinstance(trusted, list):
    trusted = []
if workdir not in trusted:
    trusted.append(workdir)
data["trustedWorkspaces"] = trusted
fd, tmp_path = tempfile.mkstemp(prefix=".ag.", suffix=".tmp", dir=str(cfg_path.parent))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    os.chmod(tmp_path, 0o600)
    os.replace(tmp_path, cfg_path)
except Exception:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
    raise
PY
	fi
	if [ "$(id -u)" -eq 0 ] && [ "${_ag_user}" != "root" ]; then
		chown -R "${_ag_user}" "${_ag_home}/.gemini" 2> "/dev/null" || true
	fi
}

_configure_hostname
_configure_cli_settings

if [ "${_ag_dry_run}" = "1" ]; then
	_ui_ok "[DRY-RUN] Serviço ${_ag_rc_file} pronto para '${_ag_name}' (user=${_ag_user})."
	exit 0
fi

_tmp_rc="$(mktemp)"
trap 'rm -f "${_tmp_rc}"' EXIT INT TERM
cat << EOF > "${_tmp_rc}"
#!/bin/sh

# PROVIDE: antigravity_remote
# REQUIRE: NETWORKING linux
# KEYWORD: shutdown

. /etc/rc.subr

name="antigravity_remote"
rcvar="antigravity_remote_enable"

load_rc_config "\${name}"

: "\${antigravity_remote_enable:=NO}"
: "\${antigravity_remote_runas:=${_ag_user}}"
: "\${antigravity_remote_home:=${_ag_home}}"
: "\${antigravity_remote_workdir:=\${antigravity_remote_home}/Workspace}"
: "\${antigravity_remote_log:=${_ag_log_file}}"
: "\${antigravity_remote_nice:=${_ag_nice}}"

pidfile="/var/run/\${name}.pid"
command="/usr/sbin/daemon"

antigravity_remote_env="HOME=\${antigravity_remote_home} USER=\${antigravity_remote_runas} LOGNAME=\${antigravity_remote_runas} PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin XDG_CONFIG_HOME=\${antigravity_remote_home}/.config XDG_DATA_HOME=\${antigravity_remote_home}/.local/share GODEBUG=${COMPAT_GODEBUG:-netdns=go,asyncpreemptoff=1}"

start_precmd="\${name}_prestart"
command_args="-f -r -R 10 -t \${name} -P \${pidfile} -u \${antigravity_remote_runas} -o \${antigravity_remote_log} /usr/bin/env -C \${antigravity_remote_workdir} \${antigravity_remote_env} /usr/bin/nice -n \${antigravity_remote_nice} /usr/local/bin/agy remote-control serve"

antigravity_remote_prestart()
{
	if [ ! -d "\${antigravity_remote_workdir}" ]; then
		install -d -o "\${antigravity_remote_runas}" -m 0755 "\${antigravity_remote_workdir}"
	fi
	if [ ! -f "\${antigravity_remote_log}" ]; then
		install -o "\${antigravity_remote_runas}" -g wheel -m 0640 /dev/null "\${antigravity_remote_log}"
	fi
}

run_rc_command "\$1"
EOF

${ELEVATE} install -o root -g wheel -m 0755 "${_tmp_rc}" "${_ag_rc_file}"
${ELEVATE} sysrc antigravity_remote_enable="YES" > "/dev/null"
if [ -f "${_ag_home}/.gemini/antigravity-cli/antigravity-oauth-token" ] && command -v agy > "/dev/null" 2>&1; then
	${ELEVATE} service antigravity_remote restart || _ui_warn "Não foi possível iniciar antigravity_remote agora."
else
	_ui_info "Serviço instalado e habilitado; execute 'agy login' e 'service antigravity_remote start'."
fi

_ui_ok "Antigravity Remote Control configurado ('${_ag_name}', rc.d + daemon(8))."
