#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Polyglot Contest Stack (SBC/ICPC + Emacs contest-mode)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." 2> "/dev/null" && pwd || true)"
if [ -f "${_setup_root}/core/ui.sh" ] && [ -f "${_setup_root}/core/elevate.sh" ]; then
	. "${_setup_root}/core/ui.sh"
	. "${_setup_root}/core/elevate.sh"
else
	_ui_step() { printf "==> %s\n" "$*"; }
	_ui_sub()  { printf "  -> %s\n" "$*"; }
	_ui_ok()   { printf "  OK %s\n" "$*"; }
	_ui_warn() { printf "  WARN %s\n" "$*" >&2; }
	ELEVATE=""
	if [ "$(id -u)" -ne 0 ]; then
		if command -v doas > "/dev/null" 2>&1; then
			ELEVATE="doas"
		elif command -v sudo > "/dev/null" 2>&1; then
			ELEVATE="sudo"
		fi
	fi
fi

if [ -f "${_setup_root}/common/languages/icpc.sh" ]; then
	ICPC_WITH_VIM=0 sh "${_setup_root}/common/languages/icpc.sh"
fi

_os="$(uname -s 2> "/dev/null" || echo Unknown)"

_ui_step "Expandindo ambiente Contest poliglota (${_os}: Rust, Go, Haskell, Node/TS, Lua)..."

case "${_os}" in
	Linux)
		if command -v apt > "/dev/null" 2>&1; then
			_apt_lua="$(apt-cache pkgnames lua5. 2> "/dev/null" | grep -E '^lua5\.[0-9]+$' | sort -V | tail -n 1 || true)"
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y \
				rustc cargo golang ghc nodejs npm ${_apt_lua} 2> "/dev/null" || \
				${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y \
					rustc cargo golang ghc nodejs ${_apt_lua} || true
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y node-typescript 2> "/dev/null" || true
		elif command -v dnf > "/dev/null" 2>&1; then
			${ELEVATE} dnf install -y rust cargo golang ghc nodejs npm lua 2> "/dev/null" || \
				${ELEVATE} dnf install -y rust cargo golang nodejs lua || true
			${ELEVATE} dnf install -y typescript 2> "/dev/null" || true
		elif command -v pacman > "/dev/null" 2>&1; then
			${ELEVATE} pacman -S --needed --noconfirm rust go ghc nodejs npm typescript lua || true
		elif command -v apk > "/dev/null" 2>&1; then
			_apk_lua="$(apk search -q 'lua5.*' 2> "/dev/null" | sed -n 's/^\(lua5\.[0-9][0-9]*\)-.*/\1/p' | sort -V | tail -n 1 || true)"
			${ELEVATE} apk add rust cargo go nodejs npm ${_apk_lua} || true
			${ELEVATE} apk add ghc typescript 2> "/dev/null" || true
		else
			_ui_warn "Gerenciador de pacotes Linux não reconhecido para perfil contest."
		fi
		;;
	FreeBSD)
		_fb_lua="$(pkg search -q '^lua[0-9]+$' 2> "/dev/null" | grep -E '^lua[0-9]+$' | sort -V | tail -n 1 || true)"
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y lang/rust lang/go lang/ghc www/node www/npm ${_fb_lua} || true
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y www/npm-typescript 2> "/dev/null" || ${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y node-typescript 2> "/dev/null" || true
		;;
	OpenBSD)
		${ELEVATE} pkg_add -I rust go ghc node lua || true
		;;
	NetBSD)
		export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
		if command -v pkgin > "/dev/null" 2>&1; then
			_nb_lua="$(pkgin search '^lua[0-9]' 2> "/dev/null" | awk '{print $1}' | sed -n 's/^\(lua[0-9][0-9]*\)-.*/\1/p' | sort -V | tail -n 1 || true)"
			${ELEVATE} pkgin -y install rust go ghc nodejs ${_nb_lua} || true
		fi
		;;
	SunOS)
		if command -v pkg > "/dev/null" 2>&1; then
			${ELEVATE} pkg install -q developer/golang runtime/nodejs runtime/lua || true
		fi
		;;
	Darwin)
		if command -v brew > "/dev/null" 2>&1; then
			brew install rust go ghc node typescript lua || true
		fi
		;;
	*)
		_ui_warn "Perfil contest poliglota não mapeado para '${_os}'."
		;;
esac

_ui_ok "Ambiente Contest poliglota pronto (compiladores SBC/ICPC + Rust, Go, Haskell, Node/TS e Lua; sem Vim)!"
