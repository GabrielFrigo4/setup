#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Wireshark Packet Capture & Permissions
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

TARGET_USER="${TARGET_USER:-${DOAS_USER:-${SUDO_USER:-$(id -un)}}}"

_wireshark_ensure_group() {
	if getent group wireshark > "/dev/null" 2>&1; then
		if command -v usermod > "/dev/null" 2>&1; then
			${ELEVATE} usermod --append --groups wireshark "${TARGET_USER}" 2> "/dev/null" || true
		elif command -v addgroup > "/dev/null" 2>&1; then
			${ELEVATE} addgroup "${TARGET_USER}" wireshark 2> "/dev/null" || true
		fi
	fi
}

if command -v wireshark > "/dev/null" 2>&1 || command -v tshark > "/dev/null" 2>&1; then
	_wireshark_ensure_group
	_ui_ok "Wireshark já está instalado; permissões de grupo verificadas para '${TARGET_USER}'."
	exit 0
fi

_ui_step "Instalando Wireshark e configurando permissões de captura..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install --yes net/wireshark
	DEVFS_CONF="/etc/devfs.rules"
	[ -f "${DEVFS_CONF}" ] || ${ELEVATE} touch "${DEVFS_CONF}"
	if ! grep -q "own.*bpf" "${DEVFS_CONF}" 2> "/dev/null"; then
		cat <<- 'EOF' | ${ELEVATE} tee -a "${DEVFS_CONF}" > "/dev/null"

		[system=10]
		add path 'bpf*' mode 0660 group wheel
		EOF
		${ELEVATE} sysrc devfs_system_ruleset="system"
		${ELEVATE} service devfs restart > "/dev/null" 2>&1 || true
	fi
	${ELEVATE} pw groupmod wheel -m "${TARGET_USER}" 2> "/dev/null" || true
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes wireshark wireshark-cli
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	${ELEVATE} apt install --yes wireshark tshark 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		if command -v winget.exe > "/dev/null" 2>&1; then
			winget.exe install --id WiresharkFoundation.Wireshark --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
		fi
	else
		${ELEVATE} pacman -S --needed --noconfirm wireshark-qt wireshark-cli
	fi
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache wireshark tshark 2> "/dev/null" || true
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install wireshark 2> "/dev/null" || true
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy wireshark 2> "/dev/null" || true
elif command -v brew > "/dev/null" 2>&1; then
	brew install --cask wireshark 2> "/dev/null" || brew install wireshark 2> "/dev/null" || true
elif command -v pkgin > "/dev/null" 2>&1; then
	${ELEVATE} pkgin -y install wireshark 2> "/dev/null" || true
elif command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add -I wireshark 2> "/dev/null" || true
elif command -v winget.exe > "/dev/null" 2>&1; then
	winget.exe install --id WiresharkFoundation.Wireshark --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
else
	_ui_err "Gerenciador de pacotes não suportado."
	exit 1
fi

_wireshark_ensure_group
_ui_ok "Wireshark instalado e usuário '${TARGET_USER}' autorizado para captura!"
