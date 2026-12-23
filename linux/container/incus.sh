#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Linux Universal Incus & LXC System Containers Setup
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando containers de sistema Incus e LXC..."

TARGET_USER="${DOAS_USER:-${SUDO_USER:-$(id -un)}}"

if command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes incus 2> "/dev/null" || true
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt install --yes incus lxc 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	${ELEVATE} pacman -S --needed --noconfirm incus lxc 2> "/dev/null" || true
fi

${ELEVATE} systemctl enable --now lxc-net.service 2> "/dev/null" || true
${ELEVATE} systemctl enable --now lxc.service 2> "/dev/null" || true
${ELEVATE} systemctl enable --now incus.socket 2> "/dev/null" || true
getent group incus-admin > "/dev/null" 2>&1 && ${ELEVATE} usermod --append --groups incus-admin "${TARGET_USER}" 2> "/dev/null" || true

if ! grep -q "^root:100000:65536" "/etc/subuid" 2> "/dev/null"; then
	echo "root:100000:65536" | ${ELEVATE} tee -a "/etc/subuid" > "/dev/null"
fi

if ! grep -q "^root:100000:65536" "/etc/subgid" 2> "/dev/null"; then
	echo "root:100000:65536" | ${ELEVATE} tee -a "/etc/subgid" > "/dev/null"
fi

${ELEVATE} systemctl restart incus 2> "/dev/null" || true

if command -v firewall-cmd > "/dev/null" 2>&1 && ${ELEVATE} firewall-cmd --state > "/dev/null" 2>&1; then
	${ELEVATE} firewall-cmd --zone=trusted --change-interface=incusbr0 > "/dev/null" 2>&1 || true
	${ELEVATE} firewall-cmd --zone=trusted --change-interface=incusbr0 --permanent > "/dev/null" 2>&1 || true
fi

if command -v iptables > "/dev/null" 2>&1 && ${ELEVATE} iptables -n -L DOCKER-USER > "/dev/null" 2>&1; then
	${ELEVATE} iptables -C DOCKER-USER -i incusbr0 -j ACCEPT > "/dev/null" 2>&1 \
		|| ${ELEVATE} iptables -I DOCKER-USER -i incusbr0 -j ACCEPT > "/dev/null" 2>&1 || true
	${ELEVATE} iptables -C DOCKER-USER -o incusbr0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT > "/dev/null" 2>&1 \
		|| ${ELEVATE} iptables -I DOCKER-USER -o incusbr0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT > "/dev/null" 2>&1 || true
fi

_ui_ok "Containers Incus configurados com sucesso!"
