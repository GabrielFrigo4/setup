#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: OpenBSD Xenodm & X11 Desktop Services
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando serviços gráficos e daemons do OpenBSD..."

for _svc in messagebus apmd xenodm; do
	${ELEVATE} rcctl enable "${_svc}" 2> "/dev/null" || true
done

for _pkg in xclip xsel feh alacritty terminus-font; do
	${ELEVATE} pkg_add -I "${_pkg}" 2> "/dev/null" || true
done

_ui_ok "Xenodm e serviços OpenBSD configurados com sucesso!"
