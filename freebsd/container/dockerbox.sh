#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: FreeBSD Dockerbox Virtualized Docker Engine
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Instalando Dockerbox (Docker daemon em Bhyve) no FreeBSD..."

${ELEVATE} pkg install -y sysutils/dockerbox sysutils/dockerbox-broker sysutils/docker-cli
${ELEVATE} pkg install -y sysutils/docker-compose > "/dev/null" 2>&1 || true

${ELEVATE} sysrc dockerbox_enable="YES" > "/dev/null" 2>&1 || true
${ELEVATE} sysrc dockerbox_broker_enable="YES" > "/dev/null" 2>&1 || true

_ui_ok "Dockerbox instalado e habilitado (inicie com 'service dockerbox start')!"
