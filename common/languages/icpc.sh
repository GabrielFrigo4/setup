#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Official SBC/ICPC Competitive Programming Stack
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
: "${ICPC_WITH_VIM:=1}"

if [ "${ICPC_WITH_VIM}" = "1" ]; then
	_ui_step "Instalando ambiente oficial SBC/ICPC (${_os}: C/C++, Java, Python 3, PyPy 3, Kotlin, Vim cru)..."
else
	_ui_step "Instalando base de compiladores SBC/ICPC (${_os}: C/C++, Java, Python 3, PyPy 3, Kotlin)..."
fi

case "${_os}" in
	Linux)
		if command -v apt > "/dev/null" 2>&1; then
			${ELEVATE} apt update
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y \
				build-essential gcc g++ clang gdb make python3 default-jdk-headless time
			[ "${ICPC_WITH_VIM}" = "1" ] && ${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y vim || true
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y pypy3 2> "/dev/null" || true
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y kotlin 2> "/dev/null" || true
		elif command -v dnf > "/dev/null" 2>&1; then
			${ELEVATE} dnf install -y gcc gcc-c++ clang gdb make python3 java-latest-openjdk-devel time
			[ "${ICPC_WITH_VIM}" = "1" ] && ${ELEVATE} dnf install -y vim-enhanced || true
			${ELEVATE} dnf install -y pypy3 2> "/dev/null" || true
			${ELEVATE} dnf install -y kotlin 2> "/dev/null" || true
		elif command -v pacman > "/dev/null" 2>&1; then
			${ELEVATE} pacman -Sy --needed --noconfirm base-devel gcc clang gdb python jdk-openjdk time
			[ "${ICPC_WITH_VIM}" = "1" ] && ${ELEVATE} pacman -S --needed --noconfirm vim || true
			${ELEVATE} pacman -S --needed --noconfirm pypy3 2> "/dev/null" || true
			${ELEVATE} pacman -S --needed --noconfirm kotlin 2> "/dev/null" || true
		elif command -v apk > "/dev/null" 2>&1; then
			_apk_jdk="$(apk search -q 'openjdk*-jdk' 2> "/dev/null" | sed -n 's/^\(openjdk[0-9][0-9]*-jdk\)-.*/\1/p' | sort -V | tail -n 1 || true)"
			${ELEVATE} apk add build-base gcc g++ clang gdb make python3 ${_apk_jdk}
			[ "${ICPC_WITH_VIM}" = "1" ] && ${ELEVATE} apk add vim || true
			${ELEVATE} apk add pypy3 2> "/dev/null" || true
			${ELEVATE} apk add kotlin 2> "/dev/null" || true
		else
			_ui_warn "Gerenciador de pacotes Linux não reconhecido para perfil icpc."
		fi
		;;
	FreeBSD)
		_fb_jdk="$(pkg search -q '^openjdk[0-9]+$' 2> "/dev/null" | grep -E '^openjdk[0-9]+$' | sort -V | tail -n 1 || true)"
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y lang/gcc lang/python3 devel/gdb devel/gmake ${_fb_jdk} || true
		[ "${ICPC_WITH_VIM}" = "1" ] && ${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y editors/vim || true
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y lang/pypy3 2> "/dev/null" || true
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y lang/kotlin 2> "/dev/null" || true
		;;
	OpenBSD)
		${ELEVATE} pkg_add -I gcc g++ python3 gdb gmake jdk || true
		[ "${ICPC_WITH_VIM}" = "1" ] && ${ELEVATE} pkg_add -I vim--no_x11 || true
		${ELEVATE} pkg_add -I pypy3 2> "/dev/null" || true
		${ELEVATE} pkg_add -I kotlin 2> "/dev/null" || true
		;;
	NetBSD)
		export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
		if command -v pkgin > "/dev/null" 2>&1; then
			${ELEVATE} pkgin -y update || true
			_nb_py="$(pkgin search '^python3[0-9]' 2> "/dev/null" | awk '{print $1}' | sed -n 's/^\(python3[0-9][0-9]*\)-.*/\1/p' | sort -V | tail -n 1 || true)"
			_nb_jdk="$(pkgin search '^openjdk[0-9]' 2> "/dev/null" | awk '{print $1}' | sed -n 's/^\(openjdk[0-9][0-9]*\)-.*/\1/p' | sort -V | tail -n 1 || true)"
			${ELEVATE} pkgin -y install clang gdb gmake ${_nb_py} ${_nb_jdk} || true
			[ "${ICPC_WITH_VIM}" = "1" ] && ${ELEVATE} pkgin -y install vim || true
			if ! command -v gcc > "/dev/null" 2>&1; then
				_nb_gcc="$(pkgin search '^gcc[0-9]' 2> "/dev/null" | awk '{print $1}' | sed -n 's/^\(gcc[0-9][0-9]*\)-.*/\1/p' | sort -V | tail -n 1 || true)"
				[ -n "${_nb_gcc}" ] && ${ELEVATE} pkgin -y install "${_nb_gcc}" || true
			fi
		else
			_ui_warn "pkgin ausente no NetBSD; instale pkgin ou comp.tgz."
		fi
		;;
	SunOS)
		if command -v pkg > "/dev/null" 2>&1; then
			_sun_py="$(pkg list -aH 'runtime/python-*' 2> "/dev/null" | awk '{print $1}' | grep -E '^runtime/python-[0-9]+$' | sort -V | tail -n 1 || true)"
			_sun_jdk="$(pkg list -aH 'runtime/java/openjdk*' 2> "/dev/null" | awk '{print $1}' | grep -E '^runtime/java/openjdk[0-9]+$' | sort -V | tail -n 1 || true)"
			${ELEVATE} pkg install -q developer/build-essential developer/clang developer/build/gnu-make ${_sun_py} ${_sun_jdk} || true
			[ "${ICPC_WITH_VIM}" = "1" ] && ${ELEVATE} pkg install -q editor/vim || true
		fi
		;;
	Darwin)
		if command -v brew > "/dev/null" 2>&1; then
			brew install gcc llvm python openjdk || true
			[ "${ICPC_WITH_VIM}" = "1" ] && brew install vim || true
			brew install pypy3 kotlin 2> "/dev/null" || true
		fi
		;;
	*)
		_ui_warn "Perfil icpc não mapeado para '${_os}'."
		;;
esac

if [ "${ICPC_WITH_VIM}" = "1" ]; then
	_ui_ok "Ambiente oficial SBC/ICPC pronto (C/C++, Java, Python 3, PyPy 3/Kotlin quando disponíveis, Vim cru)!"
else
	_ui_ok "Base de compiladores SBC/ICPC pronta (C/C++, Java, Python 3, PyPy 3/Kotlin quando disponíveis)!"
fi
