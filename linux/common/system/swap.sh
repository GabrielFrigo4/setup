#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Linux Universal 2GB Swap & Swappiness Setup
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando swap de 2GB e swappiness=10..."

_root_fs="$(findmnt -n -o FSTYPE / 2> "/dev/null" || echo "")"
_has_zram="$(swapon --show=NAME --noheadings 2> "/dev/null" | grep -c zram || true)"

if [ "${_has_zram}" -gt 0 ]; then
	_ui_info "zram ja ativo neste host; pulando criacao de /swap em disco."
elif [ ! -f "/swap" ]; then
	if [ "${_root_fs}" = "btrfs" ] && command -v btrfs > "/dev/null" 2>&1; then
		${ELEVATE} btrfs filesystem mkswapfile --size 2g --uuid clear "/swap"
	elif [ "${_root_fs}" = "btrfs" ]; then
		_ui_warn "Filesystem raiz e Btrfs sem utilitario btrfs; pulando /swap para evitar erro de CoW."
	else
		if command -v fallocate > "/dev/null" 2>&1; then
			${ELEVATE} fallocate -l 2G "/swap"
		else
			${ELEVATE} dd if=/dev/zero of="/swap" bs=1M count=2048
		fi
		${ELEVATE} chmod 0600 "/swap"
		${ELEVATE} mkswap "/swap"
	fi
	if [ -f "/swap" ]; then
		${ELEVATE} swapon "/swap"
		if ! grep -q '^/swap ' "/etc/fstab" 2> "/dev/null"; then
			echo "/swap none swap sw 0 0" | ${ELEVATE} tee -a "/etc/fstab" > "/dev/null"
		fi
	fi
fi

${ELEVATE} sysctl vm.swappiness=10 > "/dev/null" 2>&1 || true
${ELEVATE} mkdir -p "/etc/sysctl.d"
echo "vm.swappiness=10" | ${ELEVATE} tee "/etc/sysctl.d/99-swap.conf" > "/dev/null"

_ui_ok "Swap configurado com sucesso!"
