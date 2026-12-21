#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: MSYS2 Base System Setup (UCRT64)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"

_ui_step "Configurando sistema base e shell padrão (MSYS2 UCRT64)..."

pacman --needed --noconfirm -S \
	base-devel \
	binutils \
	coreutils \
	sys-utils \
	mingw-w64-cross-toolchain \
	mingw-w64-cross \
	git \
	git-crypt \
	make \
	cmake \
	openssh \
	net-utils \
	man-db \
	bash \
	zsh

_default_shell="${MSYS2_SHELL:-}"
if [ -z "${_default_shell}" ]; then
	if [ -x "/usr/bin/zsh" ]; then
		_default_shell="/usr/bin/zsh"
	else
		_default_shell="/usr/bin/bash"
	fi
fi

for _ini in /clang64.ini /clangarm64.ini /mingw64.ini /msys2.ini /ucrt64.ini; do
	[ -f "${_ini}" ] || continue
	if [ -n "${MSYS2_SHELL:-}" ]; then
		_tmp="${_ini}.tmp.$$"
		grep -v '^SHELL=' "${_ini}" > "${_tmp}" || true
		printf 'SHELL=%s\n' "${_default_shell}" >> "${_tmp}"
		mv -f "${_tmp}" "${_ini}"
	elif ! grep -Eq '^SHELL=' "${_ini}" 2> "/dev/null"; then
		printf 'SHELL=%s\n' "${_default_shell}" >> "${_ini}"
	fi
done

_ui_ok "Sistema base MSYS2 configurado com sucesso!"
