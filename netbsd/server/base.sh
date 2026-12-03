#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: NetBSD Server Baseline Provisioning
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
_setup_root="$(cd "${_dir}/../.." && pwd)"

. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
_ui_step "Provisionando baseline de servidor NetBSD..."

sh "${_setup_root}/netbsd/common/system/pkgin.sh"
sh "${_setup_root}/netbsd/common/system/doas.sh"
sh "${_setup_root}/netbsd/common/system/sysctl.sh"
for _pkg in git got tmux curl zsh; do
	${ELEVATE} pkgin -y install "${_pkg}" 2> "/dev/null" || true
done

_ui_ok "Servidor NetBSD provisionado com sucesso!"
