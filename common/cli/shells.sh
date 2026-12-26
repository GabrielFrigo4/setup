#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Interactive Shells (Bash, Zsh, Fish & Nushell)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_os_name="$(uname -s 2> "/dev/null" || echo "unknown")"

_latest_version() {
	awk '
		NF {
			orig = $0; key = ""; rest = orig
			while (match(rest, /[0-9]+/)) {
				num = substr(rest, RSTART, RLENGTH)
				sub(/^0+/, "", num)
				if (num == "") num = "0"
				while (length(num) < 12) num = "0" num
				key = key substr(rest, 1, RSTART - 1) num
				rest = substr(rest, RSTART + RLENGTH)
			}
			printf "%s\t%s\n", key rest, orig
		}
	' | LC_ALL=C sort | tail -n 1 | cut -f2-
}

_install_nu_linux_bin() {
	command -v nu > "/dev/null" 2>&1 && return 0
	[ "${_os_name}" = "Linux" ] || return 0
	command -v curl > "/dev/null" 2>&1 || return 0
	case "$(uname -m 2> "/dev/null" || true)" in
		x86_64|amd64)  _nu_arch="x86_64-unknown-linux-musl" ;;
		aarch64|arm64) _nu_arch="aarch64-unknown-linux-musl" ;;
		*) return 0 ;;
	esac
	_nu_url="$(curl -fsSL "https://api.github.com/repos/nushell/nushell/releases/latest" 2> "/dev/null" \
		| grep -Eo "https://[^\"]+${_nu_arch}\\.tar\\.gz" | head -n 1 || true)"
	[ -n "${_nu_url}" ] || return 0
	_ui_sub "Instalando Nushell (binário oficial Linux musl)..."
	_nu_tmp_base="${TMPDIR:-${TEMP:-${TMP:-/tmp}}}"
	[ -d "${_nu_tmp_base}" ] || _nu_tmp_base="/tmp"
	_nu_tmp="$(mktemp -d "${_nu_tmp_base%/}/nu_bin.XXXXXX" 2> "/dev/null" || mktemp -d 2> "/dev/null" || true)"
	[ -n "${_nu_tmp}" ] && [ -d "${_nu_tmp}" ] || { _ui_warn "Falha ao criar diretório temporário para Nushell."; return 1; }
	trap '[ -n "${_nu_tmp:-}" ] && rm -rf -- "${_nu_tmp}"' EXIT INT TERM
	if curl -fsSL "${_nu_url}" | tar -xz -C "${_nu_tmp}" 2> "/dev/null"; then
		_nu_bin="$(find "${_nu_tmp}" -type f -name "nu" | head -n 1 || true)"
		if [ -n "${_nu_bin}" ]; then
			${ELEVATE} mkdir -p "/usr/local/bin"
			${ELEVATE} cp -f "${_nu_bin}" "/usr/local/bin/nu"
			${ELEVATE} chmod 0755 "/usr/local/bin/nu"
		fi
	fi
	rm -rf -- "${_nu_tmp}"
	trap - EXIT INT TERM
}

_install_shells() {
	if [ "${_os_name}" = "SunOS" ] && command -v pkg > "/dev/null" 2>&1; then
		if ! command -v bash > "/dev/null" 2>&1; then
			${ELEVATE} pkg install --accept shell/bash 2> "/dev/null" || _ui_warn "Falha ao instalar shell/bash via IPS."
		fi
		if ! command -v zsh > "/dev/null" 2>&1; then
			${ELEVATE} pkg install --accept shell/zsh 2> "/dev/null" 				|| ${ELEVATE} pkg install --accept ooce/shell/zsh 2> "/dev/null" 				|| _ui_warn "Falha ao instalar zsh (shell/zsh ou ooce/shell/zsh) via IPS."
		fi
		${ELEVATE} pkg install --accept shell/fish 2> "/dev/null" || true
		PATH="/opt/ooce/bin:${PATH}" command -v zsh > "/dev/null" 2>&1 || command -v bash > "/dev/null" 2>&1 || return 1
		return 0
	fi
	if command -v pkg > "/dev/null" 2>&1; then
		${ELEVATE} env ASSUME_ALWAYS_YES=yes pkg install -y shells/bash shells/zsh shells/fish shells/nushell
	elif command -v dnf > "/dev/null" 2>&1; then
		${ELEVATE} dnf install --assumeyes bash zsh
		if ! ${ELEVATE} dnf install --assumeyes fish 2> "/dev/null"; then
			${ELEVATE} dnf config-manager --set-enabled crb 2> "/dev/null" || true
			${ELEVATE} dnf install --assumeyes epel-release 2> "/dev/null" || true
			${ELEVATE} dnf install --assumeyes fish 2> "/dev/null" || true
		fi
		${ELEVATE} dnf install --assumeyes nushell 2> "/dev/null" || _install_nu_linux_bin
	elif command -v apt-get > "/dev/null" 2>&1; then
		${ELEVATE} apt-get update -qq 2> "/dev/null" || true
		${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y bash zsh fish
		_install_nu_linux_bin
	elif command -v pacman > "/dev/null" 2>&1; then
		if [ -n "${MSYSTEM-}" ]; then
			pacman --needed --noconfirm -S bash zsh fish
		else
			${ELEVATE} pacman -S --needed --noconfirm bash zsh fish nushell
		fi
	elif command -v apk > "/dev/null" 2>&1; then
		if ! ${ELEVATE} apk add --no-cache bash zsh fish; then
			case "$(uname -v 2> "/dev/null" || true) $(cat /proc/version 2> "/dev/null" || true)" in
				*FreeBSD*) apk info -e bash zsh > "/dev/null" 2>&1 || return 1 ;;
				*) return 1 ;;
			esac
		fi
		${ELEVATE} apk add --no-cache nushell 2> "/dev/null" || command -v nu > "/dev/null" 2>&1 || _install_nu_linux_bin
	elif command -v zypper > "/dev/null" 2>&1; then
		${ELEVATE} zypper --non-interactive install bash zsh fish
		${ELEVATE} zypper --non-interactive install nushell 2> "/dev/null" || _install_nu_linux_bin
	elif command -v xbps-install > "/dev/null" 2>&1; then
		${ELEVATE} xbps-install -Sy bash zsh fish
		${ELEVATE} xbps-install -Sy nushell 2> "/dev/null" || _install_nu_linux_bin
	elif command -v brew > "/dev/null" 2>&1; then
		brew install bash zsh fish nushell
	elif command -v pkgin > "/dev/null" 2>&1; then
		${ELEVATE} pkgin -y install bash zsh fish
		${ELEVATE} pkgin -y install nushell 2> "/dev/null" || true
	elif command -v pkg_add > "/dev/null" 2>&1; then
		${ELEVATE} pkg_add -I bash zsh
		_ob_fish="$(pkg_info -Q fish 2> "/dev/null" | awk '/^fish-[0-9]/{print $1}' | _latest_version || true)"
		${ELEVATE} pkg_add -I "${_ob_fish:-fish}" 2> "/dev/null" || true
		${ELEVATE} pkg_add -I nushell 2> "/dev/null" || true
	elif command -v winget.exe > "/dev/null" 2>&1; then
		winget.exe install --id Nushell.Nushell --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	else
		_ui_err "Gerenciador de pacotes não suportado."
		exit 1
	fi
}

_set_default_zsh() {
	_zsh_bin="$(PATH="/opt/ooce/bin:${PATH}" command -v zsh 2> "/dev/null" || true)"
	[ -n "${_zsh_bin}" ] || return 0
	if [ -f "/etc/shells" ]; then
		grep -qx "${_zsh_bin}" /etc/shells 2> "/dev/null" || echo "${_zsh_bin}" | ${ELEVATE} tee -a /etc/shells > "/dev/null" 2>&1 || true
	fi
	_u_me="$(id -un 2> "/dev/null" || echo "${USER:-root}")"
	if [ "${_os_name}" = "FreeBSD" ] && command -v pw > "/dev/null" 2>&1; then
		${ELEVATE} pw usermod "${_u_me}" -s "${_zsh_bin}" > "/dev/null" 2>&1 || true
	else
		${ELEVATE} chsh -s "${_zsh_bin}" "${_u_me}" > "/dev/null" 2>&1 || ${ELEVATE} usermod -s "${_zsh_bin}" "${_u_me}" > "/dev/null" 2>&1 || true
	fi
}

_shells_ready=0
if command -v bash > "/dev/null" 2>&1 && command -v zsh > "/dev/null" 2>&1; then
	case "${_os_name}" in
		SunOS|OpenBSD|NetBSD) _shells_ready=1 ;;
		*)
			if command -v fish > "/dev/null" 2>&1 && { [ -n "${MSYSTEM:-}" ] || command -v nu > "/dev/null" 2>&1; }; then
				_shells_ready=1
			fi ;;
	esac
fi
if [ "${_shells_ready}" -eq 1 ]; then
	_ui_ok "Shells interativos já instalados."
else
	_ui_step "Instalando shells interativos (bash, zsh, fish, nu)..."
	_install_shells
fi

if command -v zsh > "/dev/null" 2>&1; then
	_set_default_zsh
	_ui_ok "Shells configurados com sucesso!"
else
	_ui_warn "zsh não está disponível após a instalação; verifique os repositórios do sistema."
fi
