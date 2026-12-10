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

_ui_step "Instalando ambiente oficial SBC/ICPC (${_os}: C/C++, Java, Python 3, PyPy 3, Kotlin, Vim cru)..."

case "${_os}" in
	Linux)
		if command -v apt-get > "/dev/null" 2>&1; then
			${ELEVATE} apt-get update
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y \
				build-essential gcc g++ clang gdb make python3 default-jdk-headless vim time
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y pypy3 2> "/dev/null" || true
			${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y kotlin 2> "/dev/null" || true
		elif command -v dnf > "/dev/null" 2>&1; then
			${ELEVATE} dnf install -y gcc gcc-c++ clang gdb make python3 java-latest-openjdk-devel vim-enhanced time || \
				${ELEVATE} dnf install -y gcc gcc-c++ clang gdb make python3 java-21-openjdk-devel vim-enhanced time
			${ELEVATE} dnf install -y pypy3 2> "/dev/null" || true
			${ELEVATE} dnf install -y kotlin 2> "/dev/null" || true
		elif command -v pacman > "/dev/null" 2>&1; then
			${ELEVATE} pacman -Sy --needed --noconfirm base-devel gcc clang gdb python jdk-openjdk vim time
			${ELEVATE} pacman -S --needed --noconfirm pypy3 2> "/dev/null" || true
			${ELEVATE} pacman -S --needed --noconfirm kotlin 2> "/dev/null" || true
		elif command -v apk > "/dev/null" 2>&1; then
			${ELEVATE} apk add build-base gcc g++ clang gdb make python3 openjdk21-jdk vim || \
				${ELEVATE} apk add build-base gcc g++ clang gdb make python3 openjdk17-jdk vim
			${ELEVATE} apk add pypy3 2> "/dev/null" || true
			${ELEVATE} apk add kotlin 2> "/dev/null" || true
		else
			_ui_warn "Gerenciador de pacotes Linux não reconhecido para perfil icpc."
		fi
		;;
	FreeBSD)
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y lang/gcc python3 vim gdb gmake openjdk21 || \
			${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y lang/gcc python3 vim gdb gmake openjdk17 || true
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y pypy3 2> "/dev/null" || true
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y kotlin 2> "/dev/null" || true
		;;
	OpenBSD)
		${ELEVATE} pkg_add -I gcc g++ python3 vim--no_x11 gdb gmake jdk || true
		${ELEVATE} pkg_add -I pypy3 2> "/dev/null" || true
		${ELEVATE} pkg_add -I kotlin 2> "/dev/null" || true
		;;
	NetBSD)
		export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
		if command -v pkgin > "/dev/null" 2>&1; then
			${ELEVATE} pkgin -y update || true
			${ELEVATE} pkgin -y install clang python312 vim gdb gmake openjdk17 || \
				${ELEVATE} pkgin -y install clang vim gdb gmake || true
			if ! command -v gcc > "/dev/null" 2>&1; then
				${ELEVATE} pkgin -y install gcc14 || ${ELEVATE} pkgin -y install gcc13 || true
			fi
		else
			_ui_warn "pkgin ausente no NetBSD; instale pkgin ou comp.tgz."
		fi
		;;
	SunOS)
		if command -v pkg > "/dev/null" 2>&1; then
			${ELEVATE} pkg install -q developer/build-essential developer/clang runtime/python-312 runtime/java/openjdk17 editor/vim developer/build/gnu-make || true
		fi
		;;
	Darwin)
		if command -v brew > "/dev/null" 2>&1; then
			brew install gcc llvm python openjdk vim || true
			brew install pypy3 kotlin 2> "/dev/null" || true
		fi
		;;
	*)
		_ui_warn "Perfil icpc não mapeado para '${_os}'."
		;;
esac

_ui_ok "Ambiente oficial SBC/ICPC pronto (C/C++, Java, Python 3, PyPy 3/Kotlin quando disponíveis, Vim cru)!"
