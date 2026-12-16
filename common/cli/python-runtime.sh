#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Minimal Python 3 Standard Library Runtime
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/core/pkg.sh"

### ================================
### RUNTIME VERIFICATION
### ================================
_has_python3() {
	command -v python3 > "/dev/null" 2>&1 && python3 -B -c "import sys" > "/dev/null" 2>&1
}

_latest_version() {
	awk '
		NF {
			orig = $0
			key = ""
			rest = orig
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

if _has_python3; then
	_ui_ok "Runtime python3 mínimo já disponível ($(command -v python3))."
	exit 0
fi

_ui_step "Instalando runtime mínimo python3 (apenas stdlib)..."

### ================================
### PACKAGE MANAGER DISPATCH
### ================================
case "${DETECTED_PKG_MGR:-unknown}" in
	pkg)
		_pkg_install lang/python3
		;;
	dnf|tdnf|zypper|apk|xbps)
		_pkg_install python3
		;;
	apt)
		${ELEVATE:-} apt update --quiet 2> "/dev/null" || true
		${ELEVATE:-} env DEBIAN_FRONTEND=noninteractive apt install --yes --no-install-recommends python3
		;;
	pacman)
		if [ -n "${MSYSTEM:-}" ]; then
			_pkg_install mingw-w64-ucrt-x86_64-python
		else
			_pkg_install python
		fi
		;;
	brew)
		_pkg_install python
		;;
	pkg_add)
		${ELEVATE:-} pkg_add -I python3
		;;
	pkgin)
		_nb_py="$(pkgin search '^python3[0-9]' 2> "/dev/null" | awk '{print $1}' | sed -n 's/^\(python3[0-9][0-9]*\)-.*/\1/p' | _latest_version || true)"
		[ -n "${_nb_py}" ] || { _ui_err "Falha ao resolver pacote python3 dinâmico no pkgin."; exit 1; }
		_pkg_install "${_nb_py}"
		;;
	ips)
		_ips_py="$(pkg list -aH 'runtime/python-3*' 2> "/dev/null" | awk '{print $1}' | _latest_version || true)"
		[ -n "${_ips_py}" ] || { _ui_err "Falha ao resolver pacote python3 dinâmico no IPS."; exit 1; }
		${ELEVATE:-} pkg install --accept "${_ips_py}"
		;;
	winget)
		_wg_py="$(winget.exe search --id Python.Python.3. --source winget 2> "/dev/null" | grep -oE 'Python\.Python\.3\.[0-9]+' | _latest_version || true)"
		[ -n "${_wg_py}" ] || { _ui_err "Falha ao resolver pacote python3 dinâmico no winget."; exit 1; }
		winget.exe install --id "${_wg_py}" --exact --accept-package-agreements --accept-source-agreements
		;;
	*)
		_ui_err "Gerenciador de pacotes não suportado para python3: ${DETECTED_PKG_MGR:-unknown}"
		exit 1
		;;
esac

if ! _has_python3; then
	_ui_err "Instalação concluída, mas o executável 'python3' não está disponível no PATH."
	exit 1
fi

_ui_ok "Runtime python3 mínimo instalado com sucesso!"
