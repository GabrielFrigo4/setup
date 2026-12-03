#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: OpenBSD Desktop Base Packages
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Instalando pacotes essenciais no OpenBSD via pkg_add..."

${ELEVATE} pkg_add -I \
	zsh \
	bash \
	git \
	got \
	curl \
	tmux \
	python3 \
	gmake || true

for _opt in gh git-lfs wget ripgrep fd eza bat zoxide neovim vim helix emacs; do
	${ELEVATE} pkg_add -I "${_opt}" 2> "/dev/null" || true
done

_ui_ok "Pacotes base OpenBSD instalados com sucesso!"
