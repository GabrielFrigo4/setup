#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: NetBSD Desktop Base Packages
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
_ui_step "Instalando pacotes essenciais no NetBSD via pkgin..."

if ! command -v pkgin > "/dev/null" 2>&1; then
	_ui_err "Gerenciador pkgin não encontrado. Execute netbsd/common/system/pkgin.sh primeiro."
	exit 1
fi

for _pkg in zsh bash git got curl tmux gmake; do
	${ELEVATE} pkgin -y install "${_pkg}" 2> "/dev/null" || true
done

for _opt in gh git-lfs wget ripgrep fd-find eza bat zoxide neovim vim emacs python312 python313; do
	${ELEVATE} pkgin -y install "${_opt}" 2> "/dev/null" || true
done

_ui_ok "Pacotes base NetBSD instalados com sucesso!"
