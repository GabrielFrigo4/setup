#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: NetBSD Pkgin Package Manager Bootstrap
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"

if ! command -v pkgin > "/dev/null" 2>&1; then
	_ui_step "Instalando gerenciador pkgin via pkg_add..."
	_arch="$(uname -m 2> "/dev/null" || echo amd64)"
	_rel="$(uname -r 2> "/dev/null" | cut -d_ -f1 || true)"
	[ -n "${_rel}" ] || { _ui_err "Não foi possível detectar a versão do NetBSD via uname -r."; exit 1; }
	_pkg_url="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/${_arch}/${_rel}/All"
	PKG_PATH="${PKG_PATH:-${_pkg_url}}" ${ELEVATE} pkg_add pkgin 2> "/dev/null" || \
		${ELEVATE} pkg_add pkgin 2> "/dev/null" || true
fi

if command -v pkgin > "/dev/null" 2>&1; then
	_ui_sub "Atualizando índice de pacotes pkgsrc via pkgin..."
	${ELEVATE} pkgin -y update 2> "/dev/null" || true
	_ui_ok "Gerenciador pkgin pronto para uso!"
else
	_ui_warn "pkgin não pôde ser instalado automaticamente; verifique PKG_PATH."
fi
