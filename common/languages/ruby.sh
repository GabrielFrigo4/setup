#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Ruby Stack & Native Extension Headers
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." 2> "/dev/null" && pwd || true)"
if [ -f "${_setup_root}/core/ui.sh" ] && [ -f "${_setup_root}/core/elevate.sh" ]; then
	. "${_setup_root}/core/ui.sh"
	. "${_setup_root}/core/elevate.sh"
else
	_ui_step() { printf "==> %s\n" "$*"; }
	_ui_sub()  { printf "  -> %s\n" "$*"; }
	_ui_ok()   { printf "  OK %s\n" "$*"; }
	_ui_err()  { printf "  FAIL %s\n" "$*" >&2; }
	ELEVATE=""
	if [ "$(id -u)" -ne 0 ]; then
		if command -v doas > "/dev/null" 2>&1 && { [ -f "/etc/doas.conf" ] || [ -f "/usr/local/etc/doas.conf" ] || [ -f "/usr/pkg/etc/doas.conf" ]; }; then
			ELEVATE="doas"
		elif command -v sudo > "/dev/null" 2>&1; then
			ELEVATE="sudo"
		elif command -v doas > "/dev/null" 2>&1; then
			ELEVATE="doas"
		fi
	fi
fi

_os="$(uname -s 2> "/dev/null" || echo unknown)"
[ "${_os}" = "NetBSD" ] && export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
[ "${_os}" = "OpenBSD" ] && export PATH="/usr/local/bin:/usr/local/sbin:${PATH}"

### --------------------------------
### RUBY RUNTIME RESOLUTION
### --------------------------------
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

_ruby_has_headers() {
	_rb="$1"
	[ -x "${_rb}" ] || return 1
	_hdr="$("${_rb}" -rrbconfig -e 'print RbConfig::CONFIG["rubyhdrdir"]' 2> "/dev/null" || true)"
	[ -n "${_hdr}" ] && [ -f "${_hdr}/ruby.h" ]
}

_has_ruby_dev() {
	if [ "${_os}" = "Darwin" ]; then
		for _cand in /opt/homebrew/opt/ruby/bin/ruby /usr/local/opt/ruby/bin/ruby; do
			_ruby_has_headers "${_cand}" && [ -x "$(dirname "${_cand}")/gem" ] && return 0
		done
		_rb="$(command -v ruby 2> "/dev/null" || true)"
		[ -n "${_rb}" ] && [ "${_rb}" != "/usr/bin/ruby" ] && command -v gem > "/dev/null" 2>&1 && _ruby_has_headers "${_rb}" && return 0
		return 1
	fi
	if command -v ruby > "/dev/null" 2>&1 && command -v gem > "/dev/null" 2>&1; then
		_ruby_has_headers "$(command -v ruby)" && return 0
	fi
	for _cand in /usr/local/bin/ruby[0-9]* /usr/pkg/bin/ruby[0-9]*; do
		[ -x "${_cand}" ] || continue
		_sfx="${_cand##*ruby}"
		_gem="$(dirname "${_cand}")/gem${_sfx}"
		[ -x "${_gem}" ] && _ruby_has_headers "${_cand}" && return 0
	done
	return 1
}

_has_libyaml_headers() {
	if [ -z "${MSYSTEM-}" ] && { command -v scoop > "/dev/null" 2>&1 || command -v winget.exe > "/dev/null" 2>&1; }; then
		case "${_os}" in
			MINGW*|MSYS*|CYGWIN*|Windows_NT) return 0 ;;
		esac
	fi
	if command -v pkg-config > "/dev/null" 2>&1 && pkg-config --exists yaml-0.1 2> "/dev/null"; then
		return 0
	fi
	for _yinc in 		/usr/include/yaml.h 		/usr/local/include/yaml.h 		/usr/pkg/include/yaml.h 		/opt/homebrew/include/yaml.h 		/opt/homebrew/opt/libyaml/include/yaml.h 		/usr/local/opt/libyaml/include/yaml.h 		"${MINGW_PREFIX:-/ucrt64}/include/yaml.h"; do
		[ -f "${_yinc}" ] && return 0
	done
	return 1
}

if _has_ruby_dev && _has_libyaml_headers; then
	_ui_ok "Ruby, RubyGems e headers nativos (ruby.h, yaml.h) já instalados."
	exit 0
fi

_ui_step "Instalando Ruby, RubyGems e headers de desenvolvimento (ruby.h, libyaml)..."

### --------------------------------
### PACKAGE MANAGER DISPATCH
### --------------------------------
if [ "${_os}" = "SunOS" ] && command -v pkg > "/dev/null" 2>&1; then
	_ips_rb="$(pkg list -aH 'runtime/ruby-*' 2> "/dev/null" | awk '{print $1}' | _latest_version || true)"
	[ -n "${_ips_rb}" ] || _ips_rb="runtime/ruby"
	${ELEVATE} pkg install --accept "${_ips_rb}" library/libyaml
elif [ "${_os}" = "FreeBSD" ] || { [ "${_os}" != "SunOS" ] && command -v pkg > "/dev/null" 2>&1; }; then
	${ELEVATE} pkg install --yes ruby devel/ruby-gems libyaml
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes ruby ruby-devel rubygems libyaml-devel
elif command -v tdnf > "/dev/null" 2>&1; then
	${ELEVATE} tdnf install --assumeyes ruby ruby-devel rubygems libyaml-devel
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update --quiet 2> "/dev/null" || true
	${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install --yes ruby ruby-dev libyaml-dev
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		pacman -S --needed --noconfirm mingw-w64-ucrt-x86_64-ruby mingw-w64-ucrt-x86_64-libyaml
	else
		${ELEVATE} pacman -S --needed --noconfirm ruby rubygems libyaml
	fi
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache ruby ruby-dev yaml-dev
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install ruby ruby-devel libyaml-devel
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy ruby ruby-devel libyaml-devel
elif command -v brew > "/dev/null" 2>&1; then
	brew install ruby libyaml
elif command -v pkg_add > "/dev/null" 2>&1 && [ "${_os}" = "OpenBSD" ]; then
	_ob_br="$(pkg_info -Q ruby 2> "/dev/null" | sed -n 's/^ruby-\([0-9][0-9]*\.[0-9][0-9]*\)\..*/\1/p' | _latest_version || true)"
	[ -n "${_ob_br}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote Ruby via pkg_add."; exit 1; }
	${ELEVATE} pkg_add -I "ruby%${_ob_br}" libyaml
elif command -v pkgin > "/dev/null" 2>&1; then
	export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
	_nb_rb="$(pkgin search '^ruby[0-9]' 2> "/dev/null" | awk '{print $1}' | sed -n 's/^\(ruby[0-9][0-9]*\)-.*/\1/p' | _latest_version || true)"
	[ -n "${_nb_rb}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote Ruby via pkgin."; exit 1; }
	${ELEVATE} pkgin -y install "${_nb_rb}" libyaml
elif command -v scoop > "/dev/null" 2>&1; then
	scoop install ruby
elif command -v winget.exe > "/dev/null" 2>&1; then
	_wg_rb="$(winget.exe search --id RubyInstallerTeam.RubyWithDevKit. --source winget 2> "/dev/null" | grep -oE 'RubyInstallerTeam\.RubyWithDevKit\.[0-9]+\.[0-9]+' | _latest_version || true)"
	[ -n "${_wg_rb}" ] || { _ui_err "Falha ao resolver dinamicamente o pacote RubyInstaller via winget."; exit 1; }
	winget.exe install --id "${_wg_rb}" --exact --accept-package-agreements --accept-source-agreements
else
	_ui_err "Gerenciador de pacotes compatível não encontrado para Ruby."
	exit 1
fi

_ui_ok "Ruby e headers nativos (ruby.h, libyaml) instalados com sucesso!"
