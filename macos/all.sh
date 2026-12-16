#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: macOS Complete Desktop Bundle
# ----------------------------------------------------------------
set -eu

_dir="$(cd "$(dirname "$0")" && pwd)"
_setup_root="$(cd "${_dir}/.." && pwd)"
_common="${_setup_root}/common"

. "${_setup_root}/core/ui.sh"

if [ -x "/opt/homebrew/bin/brew" ]; then
	eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x "/usr/local/bin/brew" ]; then
	eval "$(/usr/local/bin/brew shellenv)"
fi

_ui_step "Iniciando provisionamento completo do macOS..."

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
_run "${_dir}/bootstrap-brew.sh"
_run "${_common}/cli/core.sh"
_run "${_common}/cli/tmux.sh"
_run "${_common}/vcs/tools.sh"
_run "${_common}/editors/install.sh"
_run "${_common}/fonts/fonts.sh"
_run "${_common}/languages/python.sh"
_run "${_common}/languages/java.sh"
_run "${_common}/languages/ruby.sh"
_run "${_common}/linters/prettier.sh"
_run "${_common}/linters/ruff.sh"
_run "${_common}/linters/mermaid.sh"
_run "${_common}/docs/typst.sh"
_run "${_common}/ai/ollama.sh"

_ui_ok "Instalação do ambiente macOS finalizada com sucesso!"
