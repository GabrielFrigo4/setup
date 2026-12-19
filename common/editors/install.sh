#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Code Editors Package Installation
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_sel="${1:-all}"
_want_nvim=0; _want_vim=0; _want_emacs=0; _want_helix=0; _want_extra=0
case ",${_sel}," in
	*,all,*|,,) _want_nvim=1; _want_vim=1; _want_emacs=1; _want_helix=1; _want_extra=1 ;;
	*)
		case ",${_sel}," in *,neovim,*|*,nvim,*) _want_nvim=1 ;; esac
		case ",${_sel}," in *,vim,*)            _want_vim=1 ;; esac
		case ",${_sel}," in *,emacs,*)          _want_emacs=1 ;; esac
		case ",${_sel}," in *,helix,*|*,hx,*)   _want_helix=1 ;; esac
		;;
esac

_add_pkg() { _pkgs="${_pkgs:+${_pkgs} }$1"; }
_pkgs=""

_ui_step "Instalando editores selecionados (${_sel})..."

if command -v pkg > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "editors/neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "editors/vim"
	[ "${_want_emacs}" -eq 1 ] && _add_pkg "editors/emacs editors/emacs-lucid"
	[ "${_want_helix}" -eq 1 ] && _add_pkg "editors/helix"
	[ "${_want_extra}" -eq 1 ] && _add_pkg "editors/micro editors/vscode"
	[ -n "${_pkgs}" ] && ${ELEVATE} pkg install --yes ${_pkgs} 2> "/dev/null" || true
elif command -v dnf > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim-enhanced"
	[ "${_want_emacs}" -eq 1 ] && _add_pkg "emacs emacs-lucid"
	[ "${_want_helix}" -eq 1 ] && _add_pkg "helix"
	[ "${_want_extra}" -eq 1 ] && _add_pkg "micro"
	[ -n "${_pkgs}" ] && ${ELEVATE} dnf install --assumeyes ${_pkgs} 2> "/dev/null" || true
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim"
	[ "${_want_emacs}" -eq 1 ] && _add_pkg "emacs emacs-lucid"
	[ "${_want_extra}" -eq 1 ] && _add_pkg "micro"
	[ -n "${_pkgs}" ] && ${ELEVATE} apt install --yes ${_pkgs} 2> "/dev/null" || true
	[ "${_want_helix}" -eq 1 ] && ${ELEVATE} apt install --yes helix 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		[ "${_want_emacs}" -eq 1 ] && _add_pkg "mingw-w64-ucrt-x86_64-emacs"
		[ "${_want_extra}" -eq 1 ] && _add_pkg "mingw-w64-ucrt-x86_64-micro"
		[ -n "${_pkgs}" ] && pacman --needed --noconfirm -S ${_pkgs}
	else
		[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
		[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim"
		[ "${_want_emacs}" -eq 1 ] && _add_pkg "emacs"
		[ "${_want_helix}" -eq 1 ] && _add_pkg "helix"
		[ "${_want_extra}" -eq 1 ] && _add_pkg "micro"
		[ -n "${_pkgs}" ] && ${ELEVATE} pacman -S --needed --noconfirm ${_pkgs}
	fi
elif command -v apk > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim"
	[ "${_want_emacs}" -eq 1 ] && _add_pkg "emacs"
	[ "${_want_helix}" -eq 1 ] && _add_pkg "helix"
	[ "${_want_extra}" -eq 1 ] && _add_pkg "micro"
	[ -n "${_pkgs}" ] && ${ELEVATE} apk add --no-cache ${_pkgs} 2> "/dev/null" || true
elif command -v zypper > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim"
	[ "${_want_emacs}" -eq 1 ] && _add_pkg "emacs"
	[ "${_want_helix}" -eq 1 ] && _add_pkg "helix"
	[ "${_want_extra}" -eq 1 ] && _add_pkg "micro"
	[ -n "${_pkgs}" ] && ${ELEVATE} zypper --non-interactive install ${_pkgs} 2> "/dev/null" || true
elif command -v xbps-install > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim"
	[ "${_want_emacs}" -eq 1 ] && _add_pkg "emacs"
	[ "${_want_helix}" -eq 1 ] && _add_pkg "helix"
	[ "${_want_extra}" -eq 1 ] && _add_pkg "micro"
	[ -n "${_pkgs}" ] && ${ELEVATE} xbps-install -Sy ${_pkgs} 2> "/dev/null" || true
elif command -v brew > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim"
	[ "${_want_helix}" -eq 1 ] && _add_pkg "helix"
	[ "${_want_extra}" -eq 1 ] && _add_pkg "micro"
	[ -n "${_pkgs}" ] && brew install ${_pkgs}
	[ "${_want_emacs}" -eq 1 ] && { brew install --cask emacs 2> "/dev/null" || brew install emacs 2> "/dev/null" || true; }
elif command -v pkgin > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim"
	[ "${_want_emacs}" -eq 1 ] && _add_pkg "emacs"
	[ "${_want_helix}" -eq 1 ] && _add_pkg "helix"
	for _opt in ${_pkgs}; do ${ELEVATE} pkgin -y install "${_opt}" 2> "/dev/null" || true; done
elif command -v pkg_add > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && _add_pkg "neovim"
	[ "${_want_vim}" -eq 1 ]   && _add_pkg "vim"
	[ "${_want_emacs}" -eq 1 ] && _add_pkg "emacs"
	[ "${_want_helix}" -eq 1 ] && _add_pkg "helix"
	for _opt in ${_pkgs}; do ${ELEVATE} pkg_add -I "${_opt}" 2> "/dev/null" || true; done
elif command -v winget.exe > "/dev/null" 2>&1; then
	[ "${_want_nvim}" -eq 1 ]  && winget.exe install --id Neovim.Neovim --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	[ "${_want_helix}" -eq 1 ] && winget.exe install --id Helix.Helix --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	[ "${_want_extra}" -eq 1 ] && winget.exe install --id zyedidia.micro --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
else
	_ui_err "Gerenciador de pacotes não suportado."
	exit 1
fi

_ui_ok "Editores de código instalados com sucesso!"
