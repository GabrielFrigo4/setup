#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: OpenBSD Server Baseline Provisioning
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
_setup_root="$(cd "${_dir}/../.." && pwd)"

. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Provisionando baseline de servidor OpenBSD..."

sh "${_setup_root}/openbsd/common/system/doas.sh"
sh "${_setup_root}/openbsd/common/system/sysctl.sh"
${ELEVATE} pkg_add -I git got tmux curl zsh 2> "/dev/null" || true

_ui_ok "Servidor OpenBSD provisionado com sucesso!"
