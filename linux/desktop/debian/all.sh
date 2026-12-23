#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Debian Complete Bundle
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
_setup_root="$(cd "${_dir}/../../.." && pwd)"
_common="${_setup_root}/common"

. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Iniciando provisionamento completo do Debian..."

_run() {
	_script="$1"
	if [ -f "${_script}" ]; then
		_ui_sub "Executando: $(basename "${_script}")"
		sh "${_script}"
	fi
}

### --------------------------------
### EXECUCAO SEQUENCIAL
### --------------------------------
_run "${_dir}/system/base.sh"
_run "${_dir}/desktop/drivers.sh"
_run "${_common}/cli/core.sh"
_run "${_common}/cli/shells.sh"
_run "${_common}/vcs/tools.sh"
_run "${_common}/editors/install.sh"
_run "${_common}/graphics/xorg.sh"
_run "${_common}/graphics/compositors.sh"
_run "${_common}/graphics/windowing.sh"
_run "${_common}/graphics/shaders.sh"
_run "${_common}/wasm/emscripten.sh"
_run "${_common}/media/cli.sh"
_run "${_common}/docs/typesetting.sh"
_run "${_common}/fonts/fonts.sh"
_run "${_common}/web/browsers.sh"
_run "${_common}/security/re.sh"
_run "${_common}/security/wireshark.sh"
_run "${_setup_root}/linux/common/system/virt-groups.sh"
_run "${_common}/languages/python.sh"
_run "${_common}/languages/java.sh"
_run "${_common}/languages/ruby.sh"
_run "${_common}/linters/prettier.sh"
_run "${_common}/linters/ruff.sh"
_run "${_common}/linters/mermaid.sh"
_run "${_common}/ai/ollama.sh"

_ui_ok "Instalação do Debian finalizada com sucesso!"
exit 0
