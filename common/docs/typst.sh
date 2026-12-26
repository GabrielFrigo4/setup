#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Typst CLI Provisioning
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

if command -v typst > "/dev/null" 2>&1; then
	_ui_ok "Typst já está instalado em $(command -v typst)."
	exit 0
fi

_ui_step "Instalando Typst CLI..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install -y textproc/typst
elif command -v pacman > "/dev/null" 2>&1 && [ -z "${MSYSTEM-}" ]; then
	${ELEVATE} pacman -S --needed --noconfirm typst
elif command -v pacman > "/dev/null" 2>&1 && [ -n "${MSYSTEM-}" ]; then
	pacman --needed --noconfirm -S mingw-w64-ucrt-x86_64-typst
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache typst 2> "/dev/null" || true
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install typst 2> "/dev/null" || true
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy typst 2> "/dev/null" || true
elif command -v brew > "/dev/null" 2>&1; then
	brew install typst
elif command -v pkgin > "/dev/null" 2>&1; then
	${ELEVATE} pkgin -y install typst 2> "/dev/null" || true
elif command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add -I typst 2> "/dev/null" || true
elif command -v winget.exe > "/dev/null" 2>&1; then
	winget.exe install -e --id Typst.Typst --accept-package-agreements --accept-source-agreements
elif [ "$(uname -s)" = "Linux" ] && command -v curl > "/dev/null" 2>&1 && command -v tar > "/dev/null" 2>&1; then
	_ui_sub "Baixando binário oficial estático musl do Typst..."
	_arch="$(uname -m)"
	case "${_arch}" in
		x86_64|amd64) _target="x86_64-unknown-linux-musl" ;;
		aarch64|arm64) _target="aarch64-unknown-linux-musl" ;;
		*)
			_ui_err "Arquitetura não suportada para binário pré-compilado: ${_arch}"
			exit 1
			;;
	esac
	_tmp_base="${TMPDIR:-${TEMP:-${TMP:-/tmp}}}"
	[ -d "${_tmp_base}" ] || _tmp_base="/tmp"
	_tmp_dir="$(mktemp -d "${_tmp_base%/}/typst.XXXXXX" 2> "/dev/null" || mktemp -d 2> "/dev/null" || true)"
	[ -n "${_tmp_dir}" ] && [ -d "${_tmp_dir}" ] || { _ui_err "Falha ao criar diretório temporário em ${_tmp_base}."; exit 1; }
	trap '[ -n "${_tmp_dir:-}" ] && rm -rf -- "${_tmp_dir}"' EXIT INT TERM
	_url="https://github.com/typst/typst/releases/latest/download/typst-${_target}.tar.xz"
	if curl -fsSL -o "${_tmp_dir}/typst.tar.xz" "${_url}"; then
		tar -xf "${_tmp_dir}/typst.tar.xz" -C "${_tmp_dir}"
		mkdir -p "${HOME}/.local/bin"
		install -m 0755 "${_tmp_dir}/typst-${_target}/typst" "${HOME}/.local/bin/typst"
	fi
	rm -rf -- "${_tmp_dir}"
	trap - EXIT INT TERM
fi

if ! command -v typst > "/dev/null" 2>&1 && [ ! -x "${HOME}/.local/bin/typst" ] && command -v cargo > "/dev/null" 2>&1; then
	_ui_sub "Instalando Typst via Cargo (fallback)..."
	cargo install --locked typst-cli
fi

if command -v typst > "/dev/null" 2>&1 || [ -x "${HOME}/.local/bin/typst" ]; then
	_ui_ok "Typst CLI instalado com sucesso!"
else
	_ui_err "Não foi possível instalar o Typst CLI."
	exit 1
fi
