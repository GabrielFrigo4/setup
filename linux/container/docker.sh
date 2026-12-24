#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Docker CE Official Repositories & Engine
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Instalando Docker CE oficial..."

TARGET_USER="${TARGET_USER:-${DOAS_USER:-${SUDO_USER:-$(id -un)}}}"

if command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf config-manager addrepo --from-repofile="https://download.docker.com/linux/fedora/docker-ce.repo" 2> "/dev/null" || true
	${ELEVATE} dnf install --assumeyes docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt install --yes docker.io docker-compose 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	${ELEVATE} pacman -S --needed --noconfirm docker docker-compose 2> "/dev/null" || true
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache docker docker-cli-compose 2> "/dev/null" || true
fi

if command -v systemctl > "/dev/null" 2>&1; then
	${ELEVATE} systemctl enable --now docker 2> "/dev/null" || true
elif command -v rc-update > "/dev/null" 2>&1; then
	${ELEVATE} rc-update add docker default 2> "/dev/null" || true
	${ELEVATE} rc-service docker start 2> "/dev/null" || true
fi

if getent group docker > "/dev/null" 2>&1; then
	if command -v usermod > "/dev/null" 2>&1; then
		${ELEVATE} usermod --append --groups docker "${TARGET_USER}" 2> "/dev/null" || true
	elif command -v addgroup > "/dev/null" 2>&1; then
		${ELEVATE} addgroup "${TARGET_USER}" docker 2> "/dev/null" || true
	fi
fi

_ui_ok "Docker CE configurado para '${TARGET_USER}'!"
