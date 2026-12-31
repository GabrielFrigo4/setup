#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Oracle Cloud Infrastructure CLI (oci)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

if command -v oci > "/dev/null" 2>&1; then
	_ui_ok "Oracle Cloud CLI (oci) já está instalado."
	exit 0
fi

_install_python_oci() {
	if command -v pipx > "/dev/null" 2>&1; then
		pipx install oci-cli
	elif command -v uv > "/dev/null" 2>&1; then
		uv tool install oci-cli
	elif command -v pip3 > "/dev/null" 2>&1; then
		pip3 install --break-system-packages oci-cli 2> "/dev/null" || pip3 install oci-cli
	elif command -v pip > "/dev/null" 2>&1; then
		pip install oci-cli
	else
		return 1
	fi
}

_ui_step "Instalando Oracle Cloud Infrastructure CLI (oci)..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install --yes devel/oci-cli
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes oci-cli
elif command -v brew > "/dev/null" 2>&1; then
	brew install oci-cli
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ] && command -v winget.exe > "/dev/null" 2>&1; then
		winget.exe install --id Oracle.OCI-CLI --exact --accept-package-agreements --accept-source-agreements
	elif [ -n "${MSYSTEM-}" ]; then
		_install_python_oci || { _ui_err "winget.exe, pipx, uv ou pip não encontrado."; exit 1; }
	else
		${ELEVATE} pacman -S --needed --noconfirm oci-cli 2> "/dev/null" || _install_python_oci || { _ui_err "Falha ao instalar oci-cli."; exit 1; }
	fi
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	${ELEVATE} apt install --yes oci-cli 2> "/dev/null" || _install_python_oci || { _ui_err "Falha ao instalar oci-cli."; exit 1; }
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache oci-cli 2> "/dev/null" || _install_python_oci || { _ui_err "Falha ao instalar oci-cli."; exit 1; }
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install oci-cli 2> "/dev/null" || _install_python_oci || { _ui_err "Falha ao instalar oci-cli."; exit 1; }
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy oci-cli 2> "/dev/null" || _install_python_oci || { _ui_err "Falha ao instalar oci-cli."; exit 1; }
elif command -v winget.exe > "/dev/null" 2>&1; then
	winget.exe install --id Oracle.OCI-CLI --exact --accept-package-agreements --accept-source-agreements
elif _install_python_oci; then
	:
else
	_ui_err "Gerenciador de pacotes compatível não encontrado para oci-cli."
	exit 1
fi

_ui_ok "Oracle Cloud CLI (oci) instalado com sucesso!"
