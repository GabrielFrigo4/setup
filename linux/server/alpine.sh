#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Alpine Linux Server Baseline (OpenRC + Caddy)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Provisionando baseline de servidor Alpine Linux (OpenRC)..."

if ! command -v apk > "/dev/null" 2>&1; then
	_ui_err "Gerenciador de pacotes apk não encontrado. Esta receita é exclusiva para Alpine Linux."
	exit 1
fi

if ! command -v rc-update > "/dev/null" 2>&1 || ! command -v rc-service > "/dev/null" 2>&1; then
	_ui_err "OpenRC (rc-update/rc-service) não encontrado."
	exit 1
fi

TARGET_USER="${TARGET_USER:-${DOAS_USER:-${SUDO_USER:-$(id -un)}}}"
[ "${TARGET_USER}" = "root" ] && TARGET_USER="${ALPINE_ADMIN_USER:-alpine}"

${ELEVATE} apk update
${ELEVATE} apk upgrade --available
${ELEVATE} apk add --no-cache \
	ca-certificates \
	chrony \
	curl \
	doas \
	sudo \
	shadow \
	openssh \
	iproute2 \
	util-linux \
	iptables \
	ip6tables \
	libcap \
	tmux \
	caddy \
	caddy-openrc

if ! id "${TARGET_USER}" > "/dev/null" 2>&1; then
	${ELEVATE} adduser -D -s /bin/sh "${TARGET_USER}"
	${ELEVATE} passwd -u "${TARGET_USER}" > "/dev/null" 2>&1 || true
	_ui_warn "Usuário '${TARGET_USER}' criado; copie ~/.ssh/authorized_keys antes de encerrar a sessão atual."
fi
${ELEVATE} addgroup "${TARGET_USER}" wheel 2> "/dev/null" || true

if command -v caddy > "/dev/null" 2>&1 && command -v setcap > "/dev/null" 2>&1; then
	_caddy_bin="$(command -v caddy)"
	${ELEVATE} setcap cap_net_bind_service=+ep "${_caddy_bin}"
fi

${ELEVATE} mkdir -p "/etc/caddy" "/var/log/caddy" "/var/lib/caddy"
if getent passwd caddy > "/dev/null" 2>&1; then
	${ELEVATE} chown -R caddy:caddy "/var/log/caddy" "/var/lib/caddy" 2> "/dev/null" || true
fi

for _svc in chronyd crond sshd; do
	${ELEVATE} rc-update add "${_svc}" default > "/dev/null" 2>&1 || true
	${ELEVATE} rc-service "${_svc}" start > "/dev/null" 2>&1 || true
done

for _fw_conf in "/etc/conf.d/iptables" "/etc/conf.d/ip6tables"; do
	if [ -f "${_fw_conf}" ]; then
		if grep -q '^SAVE_ON_STOP=' "${_fw_conf}" 2> "/dev/null"; then
			${ELEVATE} sed -i 's/^SAVE_ON_STOP=.*/SAVE_ON_STOP="no"/' "${_fw_conf}"
		else
			echo 'SAVE_ON_STOP="no"' | ${ELEVATE} tee -a "${_fw_conf}" > "/dev/null"
		fi
	fi
done
${ELEVATE} rc-update add iptables boot > "/dev/null" 2>&1 || true
${ELEVATE} rc-update add ip6tables boot > "/dev/null" 2>&1 || true

_ssh_dropin="/etc/ssh/sshd_config.d/99-alpine-hardening.conf"
${ELEVATE} mkdir -p "/etc/ssh/sshd_config.d"
if ! grep -q '^[[:space:]]*Include /etc/ssh/sshd_config.d/\*\.conf' "/etc/ssh/sshd_config" 2> "/dev/null"; then
	{ echo 'Include /etc/ssh/sshd_config.d/*.conf'; cat "/etc/ssh/sshd_config"; } | ${ELEVATE} tee "/etc/ssh/sshd_config.new" > "/dev/null"
	${ELEVATE} mv "/etc/ssh/sshd_config.new" "/etc/ssh/sshd_config"
fi
cat <<- SSHEOF | ${ELEVATE} tee "${_ssh_dropin}" > "/dev/null"
	PermitRootLogin no
	PasswordAuthentication no
	KbdInteractiveAuthentication no
	PubkeyAuthentication yes
	X11Forwarding no
	MaxAuthTries 4
	AllowUsers ${TARGET_USER}
SSHEOF
${ELEVATE} chmod 0644 "${_ssh_dropin}"
if ${ELEVATE} sshd -t; then
	${ELEVATE} rc-service sshd reload > "/dev/null" 2>&1 || ${ELEVATE} rc-service sshd restart > "/dev/null" 2>&1 || true
else
	_ui_err "Validação 'sshd -t' falhou; removendo drop-in para evitar lockout."
	${ELEVATE} rm -f "${_ssh_dropin}"
	exit 1
fi

sh "${_setup_root}/common/cli/shells.sh" || true

${ELEVATE} rc-update add caddy default > "/dev/null" 2>&1 || true
if [ -f "/etc/caddy/Caddyfile" ] && ${ELEVATE} caddy validate --config "/etc/caddy/Caddyfile" > "/dev/null" 2>&1; then
	${ELEVATE} rc-service caddy restart > "/dev/null" 2>&1 || ${ELEVATE} rc-service caddy start > "/dev/null" 2>&1 || true
else
	_ui_warn "Caddy instalado e habilitado no boot; configure /etc/caddy/Caddyfile e execute: rc-service caddy start"
fi

_ui_ok "Servidor Alpine Linux provisionado com sucesso (OpenRC, Caddy, iptables, SSH hardening, ${TARGET_USER})!"
