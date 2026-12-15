#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal C/C++ Toolchain (GCC/Clang, CMake, GDB)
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

if (command -v cc > "/dev/null" 2>&1 || command -v gcc > "/dev/null" 2>&1 || command -v clang > "/dev/null" 2>&1) \
	&& command -v cmake > "/dev/null" 2>&1 \
	&& (command -v pkg-config > "/dev/null" 2>&1 || command -v pkgconf > "/dev/null" 2>&1); then
	_ui_ok "Toolchain C/C++ (compilador, CMake e pkg-config) já instalada."
	exit 0
fi

_ui_step "Instalando toolchain C/C++ multiplataforma (${_os})..."

case "${_os}" in
	Linux)
		if command -v apt > "/dev/null" 2>&1; then
			${ELEVATE} apt update
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y build-essential cmake pkg-config gdb
		elif command -v dnf > "/dev/null" 2>&1; then
			${ELEVATE} dnf install -y gcc gcc-c++ make cmake pkgconf-pkg-config gdb
		elif command -v pacman > "/dev/null" 2>&1; then
			${ELEVATE} pacman -Sy --needed --noconfirm base-devel cmake pkgconf gdb
		elif command -v apk > "/dev/null" 2>&1; then
			${ELEVATE} apk add build-base cmake pkgconf gdb
		else
			_ui_warn "Gerenciador de pacotes Linux não reconhecido para instalar toolchain C/C++."
		fi
		;;
	FreeBSD)
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y devel/gmake devel/cmake-core devel/pkgconf devel/gdb
		;;
	OpenBSD)
		${ELEVATE} pkg_add -I gmake cmake pkgconf gdb || true
		;;
	NetBSD)
		export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
		if command -v pkgin > "/dev/null" 2>&1; then
			${ELEVATE} pkgin -y update || true
			${ELEVATE} pkgin -y install gmake cmake pkgconf gdb || true
			if ! command -v cc > "/dev/null" 2>&1 && ! command -v gcc > "/dev/null" 2>&1; then
				_nb_gcc="$(pkgin search '^gcc[0-9]' 2> "/dev/null" | awk '{print $1}' | sed -n 's/^\(gcc[0-9][0-9]*\)-.*/\1/p' | sort -V | tail -n 1 || true)"
				[ -n "${_nb_gcc}" ] && ${ELEVATE} pkgin -y install "${_nb_gcc}" || true
			fi
		else
			_ui_warn "pkgin ausente no NetBSD; instale o set comp.tgz ou pkgin."
		fi
		;;
	SunOS)
		if command -v pkg > "/dev/null" 2>&1; then
			${ELEVATE} pkg install -q developer/build-essential developer/build/cmake developer/build/gnu-make developer/build/pkg-config || true
		fi
		;;
	Darwin)
		if command -v brew > "/dev/null" 2>&1; then
			brew install cmake pkg-config || true
		fi
		;;
	*)
		_ui_warn "Toolchain automática não mapeada para '${_os}'."
		;;
esac

_ui_ok "Toolchain C/C++ pronta!"
