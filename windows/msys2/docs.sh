#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: MSYS2 Document & Typesetting Toolchain (UCRT64)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"

if [ -z "${MSYSTEM-}" ]; then
	export MSYSTEM="UCRT64"
fi

if ! command -v pacman > "/dev/null" 2>&1; then
	_ui_err "Gerenciador pacman do MSYS2 não encontrado no PATH."
	exit 1
fi

_ui_step "Delegando provisionamento de editoração MSYS2 para common/docs/typesetting.sh..."
sh "${_setup_root}/common/docs/typesetting.sh"
_ui_ok "Receita de editoração MSYS2 concluída com sucesso!"
