#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Version Control Tools (Git, Got & GitHub CLI)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_has_base_vcs=0
if command -v git > "/dev/null" 2>&1 && command -v gh > "/dev/null" 2>&1 && command -v git-lfs > "/dev/null" 2>&1; then
	_has_base_vcs=1
fi

if [ "${_has_base_vcs}" -eq 0 ]; then
	_ui_step "Instalando Git, GitHub CLI e ferramentas de controle de versão..."

	if command -v pkg > "/dev/null" 2>&1; then
		${ELEVATE} pkg install --yes \
			devel/git \
			security/git-credential-oauth \
			devel/gh \
			devel/git-lfs
	elif command -v dnf > "/dev/null" 2>&1; then
		${ELEVATE} dnf install --assumeyes git gh git-lfs
	elif command -v apt > "/dev/null" 2>&1; then
		${ELEVATE} apt update -qq 2> "/dev/null" || true
		${ELEVATE} apt install --yes git gh git-lfs 2> "/dev/null" || true
	elif command -v pacman > "/dev/null" 2>&1; then
		if [ -n "${MSYSTEM-}" ]; then
			pacman --needed --noconfirm -S \
				mingw-w64-ucrt-x86_64-git \
				mingw-w64-ucrt-x86_64-github-cli
		else
			${ELEVATE} pacman -S --needed --noconfirm git github-cli git-lfs
		fi
	elif command -v apk > "/dev/null" 2>&1; then
		${ELEVATE} apk add --no-cache git github-cli git-lfs
	elif command -v zypper > "/dev/null" 2>&1; then
		${ELEVATE} zypper --non-interactive install git gh git-lfs
	elif command -v xbps-install > "/dev/null" 2>&1; then
		${ELEVATE} xbps-install -Sy git github-cli git-lfs
	elif command -v brew > "/dev/null" 2>&1; then
		brew install git gh git-lfs
	elif [ "$(uname -s 2> "/dev/null" || true)" = "OpenBSD" ] && command -v pkg_add > "/dev/null" 2>&1; then
		${ELEVATE} pkg_add git gh git-lfs
	elif command -v pkgin > "/dev/null" 2>&1; then
		${ELEVATE} pkgin -y install git gh git-lfs
	elif command -v winget.exe > "/dev/null" 2>&1; then
		winget.exe install --id Git.Git --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
		winget.exe install --id GitHub.cli --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	else
		_ui_err "Gerenciador de pacotes não suportado."
		exit 1
	fi
else
	_ui_ok "Ferramentas principais de VCS (git, gh, git-lfs) já instaladas."
fi

sh "${_setup_root}/common/vcs/got.sh" || true

_ui_ok "Ferramentas de versionamento instaladas com sucesso!"
