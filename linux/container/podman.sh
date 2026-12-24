#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Linux Universal Container Engines (Podman & Docker)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Instalando engines de container (Podman/Docker)..."

TARGET_USER="${TARGET_USER:-${DOAS_USER:-${SUDO_USER:-$(id -un)}}}"

if command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes podman
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt install --yes podman docker.io
elif command -v pacman > "/dev/null" 2>&1; then
	${ELEVATE} pacman -S --needed --noconfirm podman docker
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache podman
fi

if command -v dockerd > "/dev/null" 2>&1; then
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
fi

command -v loginctl > "/dev/null" 2>&1 && ${ELEVATE} loginctl enable-linger "${TARGET_USER}" 2> "/dev/null" || true

_ui_ok "Engines de container configuradas com sucesso!"
