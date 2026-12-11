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
		if command -v apt-get > "/dev/null" 2>&1; then
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y \
				rustc cargo golang ghc nodejs npm lua5.4 2> "/dev/null" || \
				${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y \
					rustc cargo golang ghc nodejs lua5.4 || true
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y node-typescript 2> "/dev/null" || true
		elif command -v dnf > "/dev/null" 2>&1; then
			${ELEVATE} dnf install -y rust cargo golang ghc nodejs npm lua 2> "/dev/null" || \
				${ELEVATE} dnf install -y rust cargo golang nodejs lua || true
			${ELEVATE} dnf install -y typescript 2> "/dev/null" || true
		elif command -v pacman > "/dev/null" 2>&1; then
			${ELEVATE} pacman -S --needed --noconfirm rust go ghc nodejs npm typescript lua || true
		elif command -v apk > "/dev/null" 2>&1; then
			${ELEVATE} apk add rust cargo go nodejs npm lua5.4 || true
			${ELEVATE} apk add ghc typescript 2> "/dev/null" || true
		else
			_ui_warn "Gerenciador de pacotes Linux não reconhecido para perfil contest."
		fi
		;;
	FreeBSD)
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y rust go ghc node npm lua54 || true
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y node-typescript 2> "/dev/null" || true
		;;
	OpenBSD)
		${ELEVATE} pkg_add -I rust go ghc node lua || true
		;;
	NetBSD)
		export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
		if command -v pkgin > "/dev/null" 2>&1; then
			${ELEVATE} pkgin -y install rust go ghc nodejs lua54 || true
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
