#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: NetBSD Doas & Sudo Privilege Configuration
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
_ui_step "Configurando elevação via doas e sudo no NetBSD..."

if command -v pkgin > "/dev/null" 2>&1; then
	${ELEVATE} pkgin -y install doas sudo 2> "/dev/null" || true
fi

_doas_conf="/usr/pkg/etc/doas.conf"
${ELEVATE} mkdir -p "/usr/pkg/etc" "/usr/pkg/etc/sudoers.d"
if [ ! -f "${_doas_conf}" ] || ! grep -qE '^permit[[:space:]].*:wheel' "${_doas_conf}" 2> "/dev/null"; then
	printf 'permit persist :wheel\n' | ${ELEVATE} tee "${_doas_conf}" > "/dev/null"
	${ELEVATE} chmod 0600 "${_doas_conf}"
fi

_sudo_wheel="/usr/pkg/etc/sudoers.d/wheel"
if [ ! -f "${_sudo_wheel}" ] || ! grep -q '%wheel' "${_sudo_wheel}" 2> "/dev/null"; then
	printf '%%wheel ALL=(ALL:ALL) ALL\n' | ${ELEVATE} tee "${_sudo_wheel}" > "/dev/null"
	${ELEVATE} chmod 0440 "${_sudo_wheel}"
fi

_ui_ok "Elevação NetBSD configurada em ${_doas_conf} e ${_sudo_wheel}!"
