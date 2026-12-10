#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Competitive Programming (SBC/ICPC) Vanilla Contest Stack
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

_os="$(uname -s 2> "/dev/null" || echo Unknown)"

_ui_step "Instalando ambiente de Maratona SBC/ICPC (${_os}: GCC, Clang, Python, Vim cru)..."

case "${_os}" in
	Linux)
		if command -v apt-get > "/dev/null" 2>&1; then
			${ELEVATE} apt-get update
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y \
				build-essential gcc g++ clang gdb make python3 vim time
		elif command -v dnf > "/dev/null" 2>&1; then
			${ELEVATE} dnf install -y gcc gcc-c++ clang gdb make python3 vim-enhanced time
		elif command -v pacman > "/dev/null" 2>&1; then
			${ELEVATE} pacman -Sy --needed --noconfirm base-devel gcc clang gdb python vim time
		elif command -v apk > "/dev/null" 2>&1; then
			${ELEVATE} apk add build-base gcc g++ clang gdb make python3 vim
		else
			_ui_warn "Gerenciador de pacotes Linux não reconhecido para perfil contest."
		fi
		;;
	FreeBSD)
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y lang/gcc python3 vim gdb gmake
		;;
	OpenBSD)
		${ELEVATE} pkg_add -I gcc g++ python3 vim--no_x11 gdb gmake || true
		;;
	NetBSD)
		export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
		if command -v pkgin > "/dev/null" 2>&1; then
			${ELEVATE} pkgin -y update || true
			${ELEVATE} pkgin -y install clang python312 vim gdb gmake || ${ELEVATE} pkgin -y install clang vim gdb gmake || true
			if ! command -v gcc > "/dev/null" 2>&1; then
				${ELEVATE} pkgin -y install gcc14 || ${ELEVATE} pkgin -y install gcc13 || true
			fi
		else
			_ui_warn "pkgin ausente no NetBSD; instale pkgin ou comp.tgz."
		fi
		;;
	SunOS)
		if command -v pkg > "/dev/null" 2>&1; then
			${ELEVATE} pkg install -q developer/build-essential developer/clang runtime/python-312 editor/vim developer/build/gnu-make || true
		fi
		;;
	Darwin)
		if command -v brew > "/dev/null" 2>&1; then
			brew install gcc llvm python vim || true
		fi
		;;
	*)
		_ui_warn "Perfil contest não mapeado para '${_os}'."
		;;
esac

_ui_ok "Ambiente SBC/ICPC pronto (GCC + Clang + Python + Vim cru, sem dotfiles extras)!"
