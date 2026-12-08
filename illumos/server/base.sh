#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: illumos (OmniOS) Server & CLI Environment
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Provisionando pacotes base para illumos (OmniOS)..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install -q developer/versioning/git web/curl shell/zsh || true
	${ELEVATE} pkg install -q text/gnu-grep text/gnu-sed file/gnu-findutils || true
fi

_ui_ok "Ambiente base illumos (OmniOS) provisionado com sucesso!"
