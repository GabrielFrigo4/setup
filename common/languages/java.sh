#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal OpenJDK Stack (Dynamic Latest)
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
	_ui_err()  { printf "  FAIL %s\n" "$*" >&2; }
	ELEVATE=""
	if [ "$(id -u)" -ne 0 ]; then
		if command -v doas > "/dev/null" 2>&1 && { [ -f "/etc/doas.conf" ] || [ -f "/usr/local/etc/doas.conf" ] || [ -f "/usr/pkg/etc/doas.conf" ]; }; then
			ELEVATE="doas"
		elif command -v sudo > "/dev/null" 2>&1; then
			ELEVATE="sudo"
		elif command -v doas > "/dev/null" 2>&1; then
			ELEVATE="doas"
		fi
	fi
fi

_headless="${JAVA_HEADLESS:-0}"
for _arg in "$@"; do
	case "${_arg}" in
		--headless) _headless=1 ;;
	esac
done

### --------------------------------
### JAVA RUNTIME RESOLUTION
### --------------------------------
_has_jdk() {
	if command -v javac > "/dev/null" 2>&1; then
		return 0
	fi
	for _javac_cand in \
		/usr/local/openjdk*/bin/javac \
		/usr/lib/jvm/java-*-openjdk*/bin/javac \
		/usr/lib/jvm/openjdk*/bin/javac \
		/usr/local/jdk-*/bin/javac \
		/usr/pkg/java/openjdk*/bin/javac \
		/opt/homebrew/opt/openjdk*/bin/javac \
		/usr/local/opt/openjdk*/bin/javac; do
		[ -x "${_javac_cand}" ] && return 0
	done
	return 1
}

if _has_jdk; then
	_ui_ok "OpenJDK já instalado."
	exit 0
fi

_ui_step "Resolvendo e instalando última versão disponível do OpenJDK..."

### --------------------------------
### PACKAGE MANAGER DISPATCH
### --------------------------------
if command -v pkg > "/dev/null" 2>&1; then
	_jdk_pkg="$(pkg search -q '^openjdk[0-9]+$' 2> "/dev/null" | grep -E '^openjdk[0-9]+$' | sort -V | tail -n 1 || true)"
	[ -n "${_jdk_pkg}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote OpenJDK via pkg."; exit 1; }
	if [ "${_headless}" = "1" ]; then
		${ELEVATE} pkg install --yes "java/${_jdk_pkg}-headless" 2> "/dev/null" || ${ELEVATE} pkg install --yes "java/${_jdk_pkg}"
	else
		${ELEVATE} pkg install --yes "java/${_jdk_pkg}" || ${ELEVATE} pkg install --yes "java/${_jdk_pkg}-headless"
	fi
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	_jdk_pkg="$(apt-cache pkgnames openjdk- 2> "/dev/null" | grep -E '^openjdk-[0-9]+-jdk$' | sort -V | tail -n 1 || true)"
	if [ "${_headless}" = "1" ]; then
		[ -n "${_jdk_pkg}" ] && ${ELEVATE} apt install --yes "${_jdk_pkg}-headless" 2> "/dev/null" || ${ELEVATE} apt install --yes default-jdk-headless
	else
		[ -n "${_jdk_pkg}" ] && ${ELEVATE} apt install --yes "${_jdk_pkg}" 2> "/dev/null" || ${ELEVATE} apt install --yes default-jdk
	fi
elif command -v dnf > "/dev/null" 2>&1; then
	if [ "${_headless}" = "1" ]; then
		${ELEVATE} dnf install --assumeyes java-latest-openjdk-headless java-latest-openjdk-devel 2> "/dev/null" || ${ELEVATE} dnf install --assumeyes java-latest-openjdk-devel
	else
		${ELEVATE} dnf install --assumeyes java-latest-openjdk-devel
	fi
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		if command -v scoop > "/dev/null" 2>&1; then
			scoop bucket add java > "/dev/null" 2>&1 || true
			scoop install openjdk
		elif command -v winget.exe > "/dev/null" 2>&1; then
			_winget_id="$(winget.exe search --id EclipseAdoptium.Temurin. --source winget 2> "/dev/null" | grep -oE 'EclipseAdoptium\.Temurin\.[0-9]+\.JDK' | sort -V | tail -n 1 || true)"
			[ -n "${_winget_id}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote Temurin JDK via winget."; exit 1; }
			winget.exe install --id "${_winget_id}" --exact --accept-package-agreements --accept-source-agreements
		else
			_ui_err "Nenhum instalador Windows compatível (scoop/winget) encontrado no MSYS2."
			exit 1
		fi
	else
		${ELEVATE} pacman -S --needed --noconfirm jdk-openjdk
	fi
elif command -v apk > "/dev/null" 2>&1; then
	_jdk_pkg="$(apk search -q 'openjdk*-jdk' 2> "/dev/null" | sed -n 's/^\(openjdk[0-9][0-9]*-jdk\)-.*/\1/p' | sort -V | tail -n 1 || true)"
	[ -n "${_jdk_pkg}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote OpenJDK via apk."; exit 1; }
	${ELEVATE} apk add --no-cache "${_jdk_pkg}"
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install java-devel
elif command -v xbps-install > "/dev/null" 2>&1; then
	_jdk_pkg="$(xbps-query -Rs '^openjdk[0-9]+$' 2> "/dev/null" | awk '{print $2}' | sed -n 's/^\(openjdk[0-9][0-9]*\)-.*/\1/p' | sort -V | tail -n 1 || true)"
	[ -n "${_jdk_pkg}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote OpenJDK via xbps."; exit 1; }
	${ELEVATE} xbps-install -Sy "${_jdk_pkg}"
elif command -v brew > "/dev/null" 2>&1; then
	brew install openjdk
elif command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add jdk
elif command -v pkgin > "/dev/null" 2>&1; then
	_jdk_pkg="$(pkgin search '^openjdk[0-9]' 2> "/dev/null" | awk '{print $1}' | sed -n 's/^\(openjdk[0-9][0-9]*\)-.*/\1/p' | sort -V | tail -n 1 || true)"
	[ -n "${_jdk_pkg}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote OpenJDK via pkgin."; exit 1; }
	${ELEVATE} pkgin -y install "${_jdk_pkg}"
elif command -v scoop > "/dev/null" 2>&1; then
	scoop bucket add java > "/dev/null" 2>&1 || true
	scoop install openjdk
elif command -v winget.exe > "/dev/null" 2>&1; then
	_winget_id="$(winget.exe search --id EclipseAdoptium.Temurin. --source winget 2> "/dev/null" | grep -oE 'EclipseAdoptium\.Temurin\.[0-9]+\.JDK' | sort -V | tail -n 1 || true)"
	[ -n "${_winget_id}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote Temurin JDK via winget."; exit 1; }
	winget.exe install --id "${_winget_id}" --exact --accept-package-agreements --accept-source-agreements
else
	_ui_err "Gerenciador de pacotes compatível não encontrado."
	exit 1
fi

_ui_ok "OpenJDK instalado com sucesso!"
