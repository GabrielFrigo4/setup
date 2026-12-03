#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: OpenBSD Native Doas Privilege Configuration
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_doas_conf="/etc/doas.conf"
_ui_step "Configurando elevação nativa via doas no OpenBSD..."

if [ -f "${_doas_conf}" ] && grep -qE '^permit[[:space:]].*:wheel' "${_doas_conf}" 2> "/dev/null"; then
	${ELEVATE} chmod 0600 "${_doas_conf}" 2> "/dev/null" || true
	_ui_ok "Arquivo ${_doas_conf} já configurado para :wheel."
	exit 0
fi

_tmp="$(mktemp "/tmp/doas.conf.XXXXXX")"
trap 'rm -f "${_tmp}"' EXIT INT TERM
cat <<- 'EOF' > "${_tmp}"
	permit persist :wheel
EOF

if command -v doas > "/dev/null" 2>&1 && doas -C "${_tmp}" > "/dev/null" 2>&1; then
	${ELEVATE} cp "${_tmp}" "${_doas_conf}"
	${ELEVATE} chmod 0600 "${_doas_conf}"
	_ui_ok "doas.conf validado e instalado com sucesso (0600)."
else
	_ui_err "Falha na validação sintática de ${_doas_conf}."
	exit 1
fi
