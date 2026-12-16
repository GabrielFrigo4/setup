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
_py_is_supported() {
	[ -n "${1:-}" ] && [ -x "${1:-}" ] && "$1" -B -c "import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)" > "/dev/null" 2>&1
}

_py_version() {
	"$1" -B -c "import sys; print('.'.join(map(str, sys.version_info[:3])))" 2> "/dev/null" || printf 'desconhecida\n'
}

_find_python311() {
	_cur="$(command -v python3 2> "/dev/null" || true)"
	if _py_is_supported "${_cur}"; then
		printf '%s\n' "${_cur}"
		return 0
	fi
	if [ "${DETECTED_OS:-}" = "macos" ] || [ "$(uname -s 2> "/dev/null" || true)" = "Darwin" ]; then
		_bp=""
		command -v brew > "/dev/null" 2>&1 && _bp="$(brew --prefix 2> "/dev/null" || true)"
		for _cand in \
			"${_bp:+${_bp}/bin/python3}" \
			"${_bp:+${_bp}/opt/python/libexec/bin/python3}" \
			"/opt/homebrew/bin/python3" \
			"/opt/homebrew/opt/python/libexec/bin/python3" \
			"/usr/local/bin/python3" \
			"/usr/local/opt/python/libexec/bin/python3"; do
			if _py_is_supported "${_cand}"; then
				printf '%s\n' "${_cand}"
				return 0
			fi
		done
	fi
	return 1
}

_warn_path_shadow() {
	_cur="$(command -v python3 2> "/dev/null" || true)"
	if [ "${_cur}" != "$1" ]; then
		_ui_warn "python3 >= 3.11 encontrado em '$1', mas '${_cur:-nenhum}' vem primeiro no PATH. Adicione '$(dirname "$1")' antes de '/usr/bin' no PATH."
	fi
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

_py_bin="$(_find_python311 || true)"
if [ -n "${_py_bin}" ]; then
	_warn_path_shadow "${_py_bin}"
	_ui_ok "Runtime python3 mínimo (>= 3.11) já disponível (${_py_bin})."
	exit 0
fi

_cur_py="$(command -v python3 2> "/dev/null" || true)"
if [ -n "${_cur_py}" ]; then
	_ui_warn "Encontrado python3 $(_py_version "${_cur_py}") em '${_cur_py}' (mínimo requerido: 3.11)."
fi

_ui_step "Instalando runtime mínimo python3 (apenas stdlib, >= 3.11)..."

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

_py_bin="$(_find_python311 || true)"
if [ -z "${_py_bin}" ]; then
	_cur_py="$(command -v python3 2> "/dev/null" || true)"
	if [ -n "${_cur_py}" ]; then
		_ui_err "python3 >= 3.11 requerido; encontrado $(_py_version "${_cur_py}") em '${_cur_py}'."
	else
		_ui_err "python3 >= 3.11 requerido; executável 'python3' indisponível no PATH."
	fi
	exit 1
fi

_warn_path_shadow "${_py_bin}"
_ui_ok "Runtime python3 mínimo (>= 3.11) instalado com sucesso (${_py_bin})!"
