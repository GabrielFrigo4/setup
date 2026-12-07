#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal OpenJDK 25 Stack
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
_has_jdk25() {
	for _javac_cand in \
		"/usr/local/openjdk25/bin/javac" \
		"/usr/lib/jvm/java-25-openjdk-amd64/bin/javac" \
		"/usr/lib/jvm/java-25-openjdk-arm64/bin/javac" \
		"/usr/lib/jvm/java-25-openjdk/bin/javac" \
		"/usr/lib/jvm/openjdk25/bin/javac" \
		"/usr/local/jdk-25/bin/javac" \
		"/usr/pkg/java/openjdk25/bin/javac" \
		"/opt/homebrew/opt/openjdk@25/bin/javac" \
		"/usr/local/opt/openjdk@25/bin/javac"; do
		[ -x "${_javac_cand}" ] && return 0
	done
	if command -v javac > "/dev/null" 2>&1 && javac -version 2>&1 | grep -Eq ' 25(\.|$)'; then
		return 0
	fi
	return 1
}

if _has_jdk25; then
	_ui_ok "OpenJDK 25 já instalado."
	exit 0
fi

_ui_step "Instalando OpenJDK 25..."

### --------------------------------
### PACKAGE MANAGER DISPATCH
### --------------------------------
if command -v pkg > "/dev/null" 2>&1; then
	if [ "${_headless}" = "1" ]; then
		${ELEVATE} pkg install --yes java/openjdk25-headless || ${ELEVATE} pkg install --yes java/openjdk25
	else
		${ELEVATE} pkg install --yes java/openjdk25 || ${ELEVATE} pkg install --yes java/openjdk25-headless
	fi
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	if [ "${_headless}" = "1" ]; then
		${ELEVATE} apt install --yes openjdk-25-jdk-headless 2> "/dev/null" || ${ELEVATE} apt install --yes openjdk-21-jdk-headless 2> "/dev/null" || ${ELEVATE} apt install --yes default-jdk-headless
	else
		${ELEVATE} apt install --yes openjdk-25-jdk 2> "/dev/null" || ${ELEVATE} apt install --yes openjdk-25-jdk-headless 2> "/dev/null" || ${ELEVATE} apt install --yes openjdk-21-jdk 2> "/dev/null" || ${ELEVATE} apt install --yes default-jdk
	fi
elif command -v dnf > "/dev/null" 2>&1; then
	if [ "${_headless}" = "1" ]; then
		${ELEVATE} dnf install --assumeyes java-25-openjdk-headless java-25-openjdk-devel 2> "/dev/null" || ${ELEVATE} dnf install --assumeyes java-25-openjdk-devel
	else
		${ELEVATE} dnf install --assumeyes java-25-openjdk-devel
	fi
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		if command -v winget.exe > "/dev/null" 2>&1; then
			winget.exe install --id EclipseAdoptium.Temurin.25.JDK --exact --accept-package-agreements --accept-source-agreements 2> "/dev/null" || \
				winget.exe install --id Microsoft.OpenJDK.25 --exact --accept-package-agreements --accept-source-agreements
		elif command -v scoop > "/dev/null" 2>&1; then
			scoop bucket add java > "/dev/null" 2>&1 || true
			scoop install openjdk25
		else
			_ui_err "Nenhum instalador Windows compatível (winget/scoop) encontrado no MSYS2."
			exit 1
		fi
	else
		${ELEVATE} pacman -S --needed --noconfirm jdk25-openjdk
	fi
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache openjdk25 2> "/dev/null" || ${ELEVATE} apk add --no-cache openjdk25-jdk
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install java-25-openjdk-devel
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy openjdk25
elif command -v brew > "/dev/null" 2>&1; then
	brew install openjdk@25
elif command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add jdk-25
elif command -v pkgin > "/dev/null" 2>&1; then
	${ELEVATE} pkgin -y install openjdk25
elif command -v winget.exe > "/dev/null" 2>&1; then
	winget.exe install --id EclipseAdoptium.Temurin.25.JDK --exact --accept-package-agreements --accept-source-agreements 2> "/dev/null" || \
		winget.exe install --id Microsoft.OpenJDK.25 --exact --accept-package-agreements --accept-source-agreements
elif command -v scoop > "/dev/null" 2>&1; then
	scoop bucket add java > "/dev/null" 2>&1 || true
	scoop install openjdk25
else
	_ui_err "Gerenciador de pacotes compatível não encontrado."
	exit 1
fi

_ui_ok "OpenJDK 25 instalado com sucesso!"
