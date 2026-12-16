#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: OpenBSD Desktop Complete Bundle
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
_setup_root="$(cd "${_dir}/../.." && pwd)"
_common="${_setup_root}/common"

. "${_setup_root}/core/ui.sh"

_ui_step "Iniciando provisionamento completo do desktop OpenBSD..."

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
_run "${_setup_root}/openbsd/common/system/doas.sh"
_run "${_setup_root}/openbsd/common/system/sysctl.sh"
_run "${_dir}/system/base.sh"
_run "${_dir}/gui/xenodm.sh"
_run "${_common}/cli/core.sh"
_run "${_common}/vcs/tools.sh"
_run "${_common}/editors/install.sh"
_run "${_common}/languages/python.sh"
_run "${_common}/languages/java.sh"
_run "${_common}/languages/ruby.sh"
_run "${_common}/docs/typesetting.sh"
_run "${_common}/fonts/fonts.sh"

_ui_ok "Instalação do desktop OpenBSD finalizada com sucesso!"
