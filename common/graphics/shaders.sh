#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Modern Shader Toolchains (Vulkan, Slang & DXC)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

if command -v glslang > "/dev/null" 2>&1 && command -v slangc > "/dev/null" 2>&1 && command -v dxc > "/dev/null" 2>&1; then
	_ui_ok "Toolchains de shaders (glslang, slangc, dxc) já instaladas."
	exit 0
fi

_ui_step "Detectando ecossistema e instalando Vulkan, Slang e DXC..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install --yes \
		graphics/vulkan-loader graphics/vulkan-headers graphics/vulkan-tools \
		graphics/shaderc graphics/glslang graphics/spirv-cross graphics/spirv-tools
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes --skip-unavailable \
		vulkan-loader-devel vulkan-headers vulkan-tools glslang spirv-tools jq unzip curl tar
	${ELEVATE} dnf copr enable --assumeyes rustyclanker/slang 2> "/dev/null" || true
	${ELEVATE} dnf install --assumeyes shader-slang 2> "/dev/null" || true
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	${ELEVATE} apt install --yes \
		libvulkan-dev vulkan-tools glslang-tools libshaderc-dev spirv-cross spirv-tools jq unzip curl tar
	${ELEVATE} apt install --yes slang-compiler 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		pacman --needed --noconfirm -S \
			mingw-w64-ucrt-x86_64-vulkan-devel mingw-w64-ucrt-x86_64-shaderc \
			mingw-w64-ucrt-x86_64-glslang mingw-w64-ucrt-x86_64-spirv-cross \
			mingw-w64-ucrt-x86_64-spirv-tools jq unzip curl tar
	else
		${ELEVATE} pacman -S --needed --noconfirm \
			vulkan-icd-loader vulkan-headers vulkan-tools shaderc glslang \
			spirv-cross spirv-tools shader-slang directx-shader-compiler jq unzip curl tar
	fi
fi

mkdir -p "${HOME}/.local/bin" "${HOME}/.local/opt/slang" "${HOME}/.local/opt/dxc"

_write_wrapper() {
	_tool="$1"
	_bin="$2"
	_target="${HOME}/.local/opt/${_tool}/bin/${_bin}"
	[ -f "${_target}" ] || return 0
	chmod 0755 "${_target}" 2> "/dev/null" || true
	if [ "$(uname -s)" = "FreeBSD" ]; then
		brandelf -t Linux "${_target}" 2> "/dev/null" || true
	fi
	cat <<- WRAPPER > "${HOME}/.local/bin/${_bin}"
		#!/usr/bin/env sh
		export LD_LIBRARY_PATH="\$HOME/.local/opt/${_tool}/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
		exec "\$HOME/.local/opt/${_tool}/bin/${_bin}" "\$@"
	WRAPPER
	chmod 0755 "${HOME}/.local/bin/${_bin}"
}

if ! command -v slangc > "/dev/null" 2>&1 || ! command -v slangd > "/dev/null" 2>&1; then
	if [ ! -d "${HOME}/.local/opt/slang/bin" ]; then
		_stmp_base="${TMPDIR:-${TEMP:-${TMP:-/tmp}}}"
		[ -d "${_stmp_base}" ] || _stmp_base="/tmp"
		_stmp="$(mktemp -d "${_stmp_base%/}/slang.XXXXXX" 2> "/dev/null" || mktemp -d 2> "/dev/null" || true)"
		[ -n "${_stmp}" ] && [ -d "${_stmp}" ] || { _ui_err "Falha ao criar diretório temporário para Slang."; exit 1; }
		trap '[ -n "${_stmp:-}" ] && rm -rf -- "${_stmp}"' EXIT INT TERM
		_smeta="$(curl -fsSL "https://api.github.com/repos/shader-slang/slang/releases/latest")"
		SLANG_URL="$(printf '%s' "${_smeta}" | jq -r '.assets[] | select(.name | test("linux-x86_64\\.zip$")) | .browser_download_url' | head -n 1)"
		SLANG_SHA="$(printf '%s' "${_smeta}" | jq -r '.assets[] | select(.name | test("linux-x86_64\\.zip$")) | (.digest // "") | sub("^sha256:"; "")' | head -n 1)"
		[ -n "${SLANG_URL}" ] && [ -n "${SLANG_SHA}" ] || { _ui_err "URL ou SHA256 ausente para Slang."; rm -rf "${_stmp}"; exit 1; }
		curl -fsSL "${SLANG_URL}" -o "${_stmp}/slang.zip"
		_sgot="$(sha256 -q "${_stmp}/slang.zip" 2> "/dev/null" || sha256sum "${_stmp}/slang.zip" | awk '{print $1}')"
		[ "${_sgot}" = "${SLANG_SHA}" ] || { _ui_err "Checksum SHA256 inválido para Slang."; rm -rf "${_stmp}"; exit 1; }
		mkdir -p "${HOME}/.local/opt/slang"
		unzip -o "${_stmp}/slang.zip" -d "${HOME}/.local/opt/slang"
		rm -rf -- "${_stmp}"
		trap - EXIT INT TERM
	fi
	for _bin in slangc slangd slang slangi; do
		_write_wrapper "slang" "${_bin}"
	done
fi

if ! command -v dxc > "/dev/null" 2>&1 || ! command -v dxv > "/dev/null" 2>&1; then
	if [ ! -d "${HOME}/.local/opt/dxc/bin" ]; then
		_dtmp_base="${TMPDIR:-${TEMP:-${TMP:-/tmp}}}"
		[ -d "${_dtmp_base}" ] || _dtmp_base="/tmp"
		_dtmp="$(mktemp -d "${_dtmp_base%/}/dxc.XXXXXX" 2> "/dev/null" || mktemp -d 2> "/dev/null" || true)"
		[ -n "${_dtmp}" ] && [ -d "${_dtmp}" ] || { _ui_err "Falha ao criar diretório temporário para DXC."; exit 1; }
		trap '[ -n "${_dtmp:-}" ] && rm -rf -- "${_dtmp}"' EXIT INT TERM
		_dmeta="$(curl -fsSL "https://api.github.com/repos/microsoft/DirectXShaderCompiler/releases/latest")"
		DXC_URL="$(printf '%s' "${_dmeta}" | jq -r '.assets[] | select(.name | test("linux.*x86.*64.*\\.tar\\.gz$")) | .browser_download_url' | head -n 1)"
		DXC_SHA="$(printf '%s' "${_dmeta}" | jq -r '.assets[] | select(.name | test("linux.*x86.*64.*\\.tar\\.gz$")) | (.digest // "") | sub("^sha256:"; "")' | head -n 1)"
		[ -n "${DXC_URL}" ] && [ -n "${DXC_SHA}" ] || { _ui_err "URL ou SHA256 ausente para DXC."; rm -rf "${_dtmp}"; exit 1; }
		curl -fsSL "${DXC_URL}" -o "${_dtmp}/dxc.tar.gz"
		_dgot="$(sha256 -q "${_dtmp}/dxc.tar.gz" 2> "/dev/null" || sha256sum "${_dtmp}/dxc.tar.gz" | awk '{print $1}')"
		[ "${_dgot}" = "${DXC_SHA}" ] || { _ui_err "Checksum SHA256 inválido para DXC."; rm -rf "${_dtmp}"; exit 1; }
		mkdir -p "${HOME}/.local/opt/dxc"
		tar -xf "${_dtmp}/dxc.tar.gz" -C "${HOME}/.local/opt/dxc"
		rm -rf -- "${_dtmp}"
		trap - EXIT INT TERM
	fi
	for _bin in dxc dxv; do
		_write_wrapper "dxc" "${_bin}"
	done
fi

_ui_ok "Toolchains de shaders (Vulkan, glslang, slangc, dxc) configuradas com sucesso!"
