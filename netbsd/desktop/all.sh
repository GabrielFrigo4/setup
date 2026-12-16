#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: NetBSD Desktop Complete Bundle
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
_setup_root="$(cd "${_dir}/../.." && pwd)"
_common="${_setup_root}/common"

. "${_setup_root}/core/ui.sh"

export PATH="/usr/pkg/bin:/usr/pkg/sbin:${PATH}"
_ui_step "Iniciando provisionamento completo do desktop NetBSD..."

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
_run "${_setup_root}/netbsd/common/system/pkgin.sh"
_run "${_setup_root}/netbsd/common/system/doas.sh"
_run "${_setup_root}/netbsd/common/system/sysctl.sh"
_run "${_dir}/system/base.sh"
_run "${_common}/cli/core.sh"
_run "${_common}/vcs/tools.sh"
_run "${_common}/editors/install.sh"
_run "${_common}/languages/python.sh"
_run "${_common}/languages/java.sh"
_run "${_common}/languages/ruby.sh"
_run "${_common}/fonts/fonts.sh"

_ui_ok "Instalação do desktop NetBSD finalizada com sucesso!"
