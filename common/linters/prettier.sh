#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Prettier CLI Formatter Installation
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

if command -v prettier > "/dev/null" 2>&1; then
	_ui_ok "Prettier CLI já está instalado."
	exit 0
fi

_ui_step "Instalando runtime Node e Prettier global..."

if ! command -v node > "/dev/null" 2>&1 || ! command -v npm > "/dev/null" 2>&1; then
	if command -v pkg > "/dev/null" 2>&1; then
		${ELEVATE} pkg install --yes www/node www/npm
	elif command -v dnf > "/dev/null" 2>&1; then
		${ELEVATE} dnf install --assumeyes nodejs npm
	elif command -v apt > "/dev/null" 2>&1; then
		${ELEVATE} apt install --yes nodejs npm
	elif command -v pacman > "/dev/null" 2>&1; then
		${ELEVATE} pacman -S --needed --noconfirm prettier 2> "/dev/null" || ${ELEVATE} pacman -S --needed --noconfirm nodejs npm
	elif command -v apk > "/dev/null" 2>&1; then
		${ELEVATE} apk add --no-cache nodejs npm
	elif command -v zypper > "/dev/null" 2>&1; then
		${ELEVATE} zypper --non-interactive install nodejs npm
	elif command -v xbps-install > "/dev/null" 2>&1; then
		${ELEVATE} xbps-install -Sy nodejs
	elif command -v brew > "/dev/null" 2>&1; then
		brew install prettier 2> "/dev/null" || brew install node
	elif command -v pkgin > "/dev/null" 2>&1; then
		${ELEVATE} pkgin -y install nodejs
	elif command -v pkg_add > "/dev/null" 2>&1; then
		${ELEVATE} pkg_add -I node
	fi
fi

if ! command -v prettier > "/dev/null" 2>&1 && command -v npm > "/dev/null" 2>&1; then
	${ELEVATE} npm install --global prettier
fi

_ui_ok "Prettier configurado com sucesso!"
