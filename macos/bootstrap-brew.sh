#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: macOS Xcode CLT & Homebrew Bootstrap
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/.." && pwd)"
. "${_setup_root}/core/ui.sh"

_ui_step "Verificando Xcode Command Line Tools e Homebrew no macOS..."

if [ -x "/opt/homebrew/bin/brew" ]; then
	eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x "/usr/local/bin/brew" ]; then
	eval "$(/usr/local/bin/brew shellenv)"
fi

if ! xcode-select -p > "/dev/null" 2>&1; then
	_ui_sub "Solicitando instalação de Xcode Command Line Tools..."
	xcode-select --install 2> "/dev/null" || true
fi

if ! command -v brew > "/dev/null" 2>&1; then
	_ui_sub "Instalando Homebrew..."
	NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
	if [ -x "/opt/homebrew/bin/brew" ]; then
		eval "$(/opt/homebrew/bin/brew shellenv)"
	elif [ -x "/usr/local/bin/brew" ]; then
		eval "$(/usr/local/bin/brew shellenv)"
	fi
fi

if command -v brew > "/dev/null" 2>&1; then
	brew update > "/dev/null" 2>&1 || true
	_ui_ok "Homebrew pronto em $(command -v brew)!"
else
	_ui_err "Homebrew não encontrado após tentativa de instalação."
	exit 1
fi
