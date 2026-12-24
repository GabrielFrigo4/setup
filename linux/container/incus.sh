#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Linux Universal Incus & LXC System Containers Setup
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando containers de sistema Incus e LXC..."

TARGET_USER="${TARGET_USER:-${DOAS_USER:-${SUDO_USER:-$(id -un)}}}"

if command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes incus 2> "/dev/null" || true
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt install --yes incus lxc 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	${ELEVATE} pacman -S --needed --noconfirm incus lxc 2> "/dev/null" || true
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache incus 2> "/dev/null" || true
fi

if command -v systemctl > "/dev/null" 2>&1; then
	for _unit in lxc-net.service lxc.service; do
		if systemctl list-unit-files "${_unit}" > "/dev/null" 2>&1; then
			${ELEVATE} systemctl enable --now "${_unit}" 2> "/dev/null" || true
		fi
	done
	${ELEVATE} systemctl enable --now incus.socket 2> "/dev/null" || true
elif command -v rc-update > "/dev/null" 2>&1; then
	${ELEVATE} rc-update add incusd default 2> "/dev/null" || true
	${ELEVATE} rc-service incusd start 2> "/dev/null" || true
fi

if getent group incus-admin > "/dev/null" 2>&1; then
	if command -v usermod > "/dev/null" 2>&1; then
		${ELEVATE} usermod --append --groups incus-admin "${TARGET_USER}" 2> "/dev/null" || true
	elif command -v addgroup > "/dev/null" 2>&1; then
		${ELEVATE} addgroup "${TARGET_USER}" incus-admin 2> "/dev/null" || true
	fi
fi

for _sub in /etc/subuid /etc/subgid; do
	[ -f "${_sub}" ] || continue
	if ! grep -q "^root:100000:65536" "${_sub}" 2> "/dev/null"; then
		echo "root:100000:65536" | ${ELEVATE} tee -a "${_sub}" > "/dev/null"
	fi
	if [ "${TARGET_USER}" != "root" ] && ! grep -q "^${TARGET_USER}:" "${_sub}" 2> "/dev/null"; then
		echo "${TARGET_USER}:100000:65536" | ${ELEVATE} tee -a "${_sub}" > "/dev/null"
	fi
done

if command -v systemctl > "/dev/null" 2>&1; then
	${ELEVATE} systemctl restart incus 2> "/dev/null" || true
fi

if command -v firewall-cmd > "/dev/null" 2>&1 && ${ELEVATE} firewall-cmd --state > "/dev/null" 2>&1; then
	if [ -d /sys/class/net/incusbr0 ]; then
		${ELEVATE} firewall-cmd --zone=trusted --change-interface=incusbr0 > "/dev/null" 2>&1 || true
		${ELEVATE} firewall-cmd --zone=trusted --change-interface=incusbr0 --permanent > "/dev/null" 2>&1 || true
	fi
fi

if command -v iptables > "/dev/null" 2>&1 && ${ELEVATE} iptables -n -L DOCKER-USER > "/dev/null" 2>&1; then
	${ELEVATE} iptables -C DOCKER-USER -i incusbr0 -j ACCEPT > "/dev/null" 2>&1 \
		|| ${ELEVATE} iptables -I DOCKER-USER -i incusbr0 -j ACCEPT > "/dev/null" 2>&1 || true
	${ELEVATE} iptables -C DOCKER-USER -o incusbr0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT > "/dev/null" 2>&1 \
		|| ${ELEVATE} iptables -I DOCKER-USER -o incusbr0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT > "/dev/null" 2>&1 || true
fi

_ui_ok "Containers Incus configurados com sucesso!"
