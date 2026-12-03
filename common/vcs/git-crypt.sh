#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Git-Crypt Transparent Git Encryption Tool
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

if command -v git-crypt > "/dev/null" 2>&1; then
	_ui_ok "git-crypt já está instalado."
	exit 0
fi

_ui_step "Instalando git-crypt..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install --yes security/git-crypt
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes git-crypt
elif command -v pacman > "/dev/null" 2>&1; then
	${ELEVATE} pacman -S --needed --noconfirm git-crypt
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq
	${ELEVATE} apt install --yes git-crypt
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache git-crypt
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install git-crypt
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy git-crypt
elif command -v brew > "/dev/null" 2>&1; then
	brew install git-crypt
elif command -v pkgin > "/dev/null" 2>&1; then
	${ELEVATE} pkgin -y install git-crypt
elif command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add -I git-crypt
elif command -v scoop > "/dev/null" 2>&1; then
	scoop install git-crypt
else
	_ui_warn "Gerenciador de pacotes não suportado."
	exit 1
fi

_ui_ok "git-crypt instalado com sucesso!"
