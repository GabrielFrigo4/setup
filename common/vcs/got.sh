#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Game of Trees Stack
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
	_ui_warn() { printf "  WARN %s\n" "$*"; }
	_ui_err()  { printf "  FAIL %s\n" "$*" >&2; }
	ELEVATE=""
	if [ "$(id -u)" -ne 0 ]; then
		if command -v doas > "/dev/null" 2>&1; then
			ELEVATE="doas"
		elif command -v sudo > "/dev/null" 2>&1; then
			ELEVATE="sudo"
		fi
	fi
fi

_build_from_source="${GOT_BUILD_FROM_SOURCE:-0}"
for _arg in "$@"; do
	case "${_arg}" in
		--build|--from-source) _build_from_source=1 ;;
	esac
done

if command -v got > "/dev/null" 2>&1 && command -v tog > "/dev/null" 2>&1; then
	_ui_ok "Game of Trees (got/tog) já instalado."
	exit 0
fi

_build_got_portable() {
	if ! command -v curl > "/dev/null" 2>&1 || ! command -v tar > "/dev/null" 2>&1 || ! command -v make > "/dev/null" 2>&1; then
		_ui_warn "Ferramentas de compilação (curl, tar, make) ausentes para build de got-portable."
		return 1
	fi
	_tag="$(curl -fsSL "https://api.github.com/repos/gameoftrees/got-portable/releases/latest" 2> "/dev/null" | grep -m 1 '"tag_name"' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
	if [ -z "${_tag}" ]; then
		_ui_err "Falha ao resolver dinamicamente a última release oficial de got-portable."
		return 1
	fi
	_ver="${_tag#v}"
	_tmp_base="${TMPDIR:-${TEMP:-${TMP:-/tmp}}}"
	[ -d "${_tmp_base}" ] || _tmp_base="/tmp"
	_tmp_dir="$(mktemp -d "${_tmp_base%/}/got_build.XXXXXX" 2> "/dev/null" || mktemp -d 2> "/dev/null" || true)"
	if [ -z "${_tmp_dir}" ] || [ ! -d "${_tmp_dir}" ]; then
		_ui_err "Falha ao criar diretório temporário em ${_tmp_base}."
		return 1
	fi
	trap '[ -n "${_tmp_dir:-}" ] && rm -rf -- "${_tmp_dir}"' EXIT INT TERM
	_url="https://github.com/gameoftrees/got-portable/releases/download/${_tag}/got-portable-${_ver}.tar.gz"
	_ui_sub "Compilando got-portable ${_ver} a partir do código-fonte oficial..."
	if curl -fsSL "${_url}" | tar -xz -C "${_tmp_dir}" 2> "/dev/null"; then
		_src_dir="$(find "${_tmp_dir}" -maxdepth 1 -type d -name "got-portable-*" | head -n 1 || true)"
		if [ -n "${_src_dir}" ] && [ -x "${_src_dir}/configure" ]; then
			(
				cd "${_src_dir}"
				./configure
				make -j"$(nproc 2> "/dev/null" || echo 2)"
				${ELEVATE} make install
			)
			rm -rf -- "${_tmp_dir}"
			trap - EXIT INT TERM
			return 0
		fi
	fi
	rm -rf -- "${_tmp_dir}"
	trap - EXIT INT TERM
	return 1
}

_fallback_build_or_warn() {
	if [ "${_build_from_source}" = "1" ]; then
		_build_got_portable && return 0
	fi
	_ui_warn "Pacote 'got' indisponível neste repositório; execute com --build após instalar libs de build (libbsd, libretls, libevent, ncurses)."
	return 0
}

_ui_step "Instalando Game of Trees (got / tog)..."

### --------------------------------
### PACKAGE MANAGER DISPATCH
### --------------------------------
_os_name="$(uname -s 2> "/dev/null" || echo unknown)"
if [ "${_os_name}" = "OpenBSD" ] && command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add got
elif command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install --yes devel/got
elif command -v pkgin > "/dev/null" 2>&1; then
	${ELEVATE} pkgin -y install got
elif command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add got
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	${ELEVATE} apt install --yes got
elif command -v brew > "/dev/null" 2>&1; then
	brew install got
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		_ui_warn "Game of Trees (got) não possui pacote nativo Win32/MSYS2; utilize via WSL (linux/wsl/)."
		exit 0
	elif command -v paru > "/dev/null" 2>&1; then
		paru -S --needed --noconfirm gameoftrees 2> "/dev/null" || paru -S --needed --noconfirm got-portable 2> "/dev/null" || _fallback_build_or_warn
	elif command -v yay > "/dev/null" 2>&1; then
		yay -S --needed --noconfirm gameoftrees 2> "/dev/null" || yay -S --needed --noconfirm got-portable 2> "/dev/null" || _fallback_build_or_warn
	else
		_fallback_build_or_warn
	fi
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install got 2> "/dev/null" || _fallback_build_or_warn
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes got 2> "/dev/null" || _fallback_build_or_warn
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache got 2> "/dev/null" || _fallback_build_or_warn
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy got 2> "/dev/null" || _fallback_build_or_warn
elif command -v winget.exe > "/dev/null" 2>&1 || [ "${_os_name#*NT}" != "${_os_name}" ]; then
	_ui_warn "Game of Trees (got) requer ambiente POSIX (Linux/BSD/macOS/WSL); utilize via WSL."
	exit 0
else
	_ui_err "Gerenciador de pacotes compatível não encontrado."
	exit 1
fi

if command -v got > "/dev/null" 2>&1; then
	_ui_ok "Game of Trees (got/tog) instalado com sucesso!"
fi
