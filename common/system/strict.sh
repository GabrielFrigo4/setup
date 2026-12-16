#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Strict Privilege Setup (Doas & Sudo - Password Always)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando elevação estrita (senha sempre)..."

_os_name="$(uname -s 2> "/dev/null" || echo unknown)"
_has_doas=1
_has_sudo=1
DOAS_MODE="0440"
if [ "${_os_name}" = "OpenBSD" ]; then
	TARGET_GROUP="wheel"
	DOAS_CONF="/etc/doas.conf"
	DOAS_MODE="0600"
	SUDOERS_DIR="/etc/sudoers.d"
	command -v sudo > "/dev/null" 2>&1 || _has_sudo=0
elif [ "${_os_name}" = "NetBSD" ]; then
	command -v pkgin > "/dev/null" 2>&1 && ${ELEVATE} pkgin -y install doas sudo 2> "/dev/null" || true
	TARGET_GROUP="wheel"
	DOAS_CONF="/usr/pkg/etc/doas.conf"
	DOAS_MODE="0600"
	SUDOERS_DIR="/usr/pkg/etc/sudoers.d"
elif [ "${_os_name}" = "Darwin" ]; then
	TARGET_GROUP="admin"
	DOAS_CONF=""
	_has_doas=0
	SUDOERS_DIR="/etc/sudoers.d"
elif [ "${_os_name}" = "SunOS" ]; then
	TARGET_GROUP="staff"
	DOAS_CONF=""
	_has_doas=0
	SUDOERS_DIR="/etc/sudoers.d"
	command -v sudo > "/dev/null" 2>&1 || _has_sudo=0
elif [ "${_os_name}" = "FreeBSD" ] || command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install --yes security/doas security/sudo
	TARGET_GROUP="wheel"
	DOAS_CONF="/usr/local/etc/doas.conf"
	SUDOERS_DIR="/usr/local/etc/sudoers.d"
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes opendoas sudo
	TARGET_GROUP="wheel"
	DOAS_CONF="/etc/doas.conf"
	SUDOERS_DIR="/etc/sudoers.d"
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update 2> "/dev/null" || true
	${ELEVATE} apt install --yes doas sudo
	TARGET_GROUP="sudo"
	DOAS_CONF="/etc/doas.conf"
	SUDOERS_DIR="/etc/sudoers.d"
elif command -v pacman > "/dev/null" 2>&1; then
	${ELEVATE} pacman -S --needed --noconfirm opendoas sudo
	TARGET_GROUP="wheel"
	DOAS_CONF="/etc/doas.conf"
	SUDOERS_DIR="/etc/sudoers.d"
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache doas sudo 2> "/dev/null" || true
	TARGET_GROUP="wheel"
	DOAS_CONF="/etc/doas.conf"
	SUDOERS_DIR="/etc/sudoers.d"
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install opendoas sudo 2> "/dev/null" || ${ELEVATE} zypper --non-interactive install sudo
	TARGET_GROUP="wheel"
	DOAS_CONF="/etc/doas.conf"
	SUDOERS_DIR="/etc/sudoers.d"
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy opendoas sudo
	TARGET_GROUP="wheel"
	DOAS_CONF="/etc/doas.conf"
	SUDOERS_DIR="/etc/sudoers.d"
else
	_ui_warn "Gerenciador de pacotes não suportado automaticamente."
	TARGET_GROUP="wheel"
	DOAS_CONF="/etc/doas.conf"
	SUDOERS_DIR="/etc/sudoers.d"
fi

if [ "${_has_doas}" -eq 1 ] && [ -n "${DOAS_CONF}" ]; then
	${ELEVATE} mkdir -p "$(dirname "${DOAS_CONF}")"
	if [ ! -f "${DOAS_CONF}" ] || ! grep -q "permit :${TARGET_GROUP}" "${DOAS_CONF}" 2> "/dev/null"; then
		printf 'permit :%s\n' "${TARGET_GROUP}" | ${ELEVATE} tee "${DOAS_CONF}" > "/dev/null"
		${ELEVATE} chmod "${DOAS_MODE}" "${DOAS_CONF}"
	fi
fi

if [ "${_has_sudo}" -eq 1 ]; then
	${ELEVATE} mkdir -p "${SUDOERS_DIR}"
	if [ -f "${SUDOERS_DIR}/90-cloud-init-users" ]; then
		${ELEVATE} rm -f "${SUDOERS_DIR}/90-cloud-init-users"
	fi
	if [ ! -f "${SUDOERS_DIR}/${TARGET_GROUP}" ] || ! grep -q "timestamp_timeout=0" "${SUDOERS_DIR}/${TARGET_GROUP}" 2> "/dev/null"; then
		printf 'Defaults timestamp_timeout=0\n%%%s ALL=(ALL:ALL) ALL\n' "${TARGET_GROUP}" | ${ELEVATE} tee "${SUDOERS_DIR}/${TARGET_GROUP}" > "/dev/null"
		${ELEVATE} chmod 0440 "${SUDOERS_DIR}/${TARGET_GROUP}"
	fi
fi

_ui_ok "Configurado com sucesso para o grupo '${TARGET_GROUP}' (exige senha sempre)!"
