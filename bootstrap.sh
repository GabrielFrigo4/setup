#!/usr/bin/env sh
# ----------------------------------------------------------------
# Utility: Sovereign Setup Bootstrap Installer
# ----------------------------------------------------------------
set -eu

_repo="${SETUP_REPO:-https://github.com/GabrielFrigo4/setup.git}"
_branch="${SETUP_BRANCH:-main}"

_elevate=""
if [ "$(id -u)" -ne 0 ]; then
	if command -v doas > "/dev/null" 2>&1; then
		_elevate="doas"
	elif command -v sudo > "/dev/null" 2>&1; then
		_elevate="sudo"
	fi
fi

if [ -n "${SETUP_DIR:-}" ]; then
	_dir="${SETUP_DIR}"
elif [ "$(id -u)" -eq 0 ] || [ -w "/usr/local/share" ] || [ -n "${_elevate}" ]; then
	_dir="/usr/local/share/setup"
else
	_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/setup"
fi

if ! command -v git > "/dev/null" 2>&1; then
	echo "==> Instalando Git para clonar o repositório soberano..."
	if command -v pkg > "/dev/null" 2>&1; then
		${_elevate} pkg install --yes git
	elif command -v dnf > "/dev/null" 2>&1; then
		${_elevate} dnf install --assumeyes git
	elif command -v apt > "/dev/null" 2>&1; then
		${_elevate} apt update --quiet
		${_elevate} apt install --yes git
	elif command -v pacman > "/dev/null" 2>&1; then
		if [ -n "${MSYSTEM-}" ]; then
			pacman -S --needed --noconfirm git
		else
			${_elevate} pacman -S --needed --noconfirm git
		fi
	elif command -v apk > "/dev/null" 2>&1; then
		${_elevate} apk add --no-cache git
	elif command -v zypper > "/dev/null" 2>&1; then
		${_elevate} zypper --non-interactive install git
	elif command -v xbps-install > "/dev/null" 2>&1; then
		${_elevate} xbps-install -Sy git
	elif command -v brew > "/dev/null" 2>&1; then
		brew install git
	elif command -v pkg_add > "/dev/null" 2>&1; then
		${_elevate} pkg_add git
	elif command -v pkgin > "/dev/null" 2>&1; then
		${_elevate} pkgin -y install git
	elif command -v winget.exe > "/dev/null" 2>&1; then
		winget.exe install --id Git.Git --accept-package-agreements --accept-source-agreements
	else
		echo "❌ Erro: git não encontrado e gerenciador de pacotes indisponível." >&2
		exit 1
	fi
fi

_dir_elev=""
case "${_dir}" in
	/usr/local/*) [ "$(id -u)" -ne 0 ] && [ ! -w "$(dirname "${_dir}")" ] && _dir_elev="${_elevate}" ;;
esac
if [ -d "${_dir}/.git" ]; then
	echo "==> Atualizando Setup soberano em: ${_dir}"
	${_dir_elev} git -C "${_dir}" pull --ff-only 2> "/dev/null" || ${_dir_elev} git -C "${_dir}" pull --rebase 2> "/dev/null" || true
else
	echo "==> Clonando Setup soberano em: ${_dir}"
	${_dir_elev} mkdir -p "$(dirname "${_dir}")"
	${_dir_elev} git clone --branch "${_branch}" "${_repo}" "${_dir}"
fi

chmod 0755 "${_dir}/bootstrap.sh" "${_dir}/setup.sh" 2> "/dev/null" || true
if [ -f "${_dir}/core/perms.sh" ]; then
	. "${_dir}/core/perms.sh"
	_self_heal_perms "${_dir}"
fi

exec sh "${_dir}/setup.sh" "$@"
