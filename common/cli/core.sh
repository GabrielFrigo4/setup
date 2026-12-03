#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Modern CLI Utilities
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

if command -v eza > "/dev/null" 2>&1 && command -v rg > "/dev/null" 2>&1 && command -v zoxide > "/dev/null" 2>&1; then
	_ui_ok "Utilitários CLI essenciais já instalados."
	exit 0
fi

_ui_step "Instalando utilitários essenciais de terminal..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install --yes \
		textproc/bat \
		sysutils/eza \
		sysutils/fd \
		textproc/ripgrep \
		sysutils/zoxide \
		sysutils/fastfetch
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes \
		bat \
		eza \
		fd-find \
		ripgrep \
		zoxide \
		fastfetch
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	${ELEVATE} apt install --yes \
		bat \
		eza \
		fd-find \
		ripgrep \
		zoxide 2> "/dev/null" || true

	${ELEVATE} mkdir -p "/usr/local/bin"
	if command -v batcat > "/dev/null" 2>&1 && [ ! -f "/usr/local/bin/bat" ]; then
		cat <<- 'EOF' | ${ELEVATE} tee "/usr/local/bin/bat" > "/dev/null"
			#!/usr/bin/env sh
			batcat "$@"
		EOF
		${ELEVATE} chmod 0755 "/usr/local/bin/bat"
	fi
	if command -v fdfind > "/dev/null" 2>&1 && [ ! -f "/usr/local/bin/fd" ]; then
		cat <<- 'EOF' | ${ELEVATE} tee "/usr/local/bin/fd" > "/dev/null"
			#!/usr/bin/env sh
			fdfind "$@"
		EOF
		${ELEVATE} chmod 0755 "/usr/local/bin/fd"
	fi
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		pacman --needed --noconfirm -S \
			mingw-w64-ucrt-x86_64-bat \
			mingw-w64-ucrt-x86_64-eza \
			mingw-w64-ucrt-x86_64-fd \
			mingw-w64-ucrt-x86_64-ripgrep \
			mingw-w64-ucrt-x86_64-zoxide \
			mingw-w64-ucrt-x86_64-fastfetch
	else
		${ELEVATE} pacman -S --needed --noconfirm \
			bat \
			eza \
			fd \
			ripgrep \
			zoxide \
			fastfetch
	fi
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache bat eza fd ripgrep zoxide fastfetch 2> "/dev/null" || true
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install bat eza fd ripgrep zoxide fastfetch 2> "/dev/null" || true
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy bat eza fd ripgrep zoxide fastfetch 2> "/dev/null" || true
elif command -v brew > "/dev/null" 2>&1; then
	brew install bat eza fd ripgrep zoxide fastfetch
elif command -v pkgin > "/dev/null" 2>&1; then
	for _opt in bat eza fd-find ripgrep zoxide; do
		${ELEVATE} pkgin -y install "${_opt}" 2> "/dev/null" || true
	done
elif command -v pkg_add > "/dev/null" 2>&1; then
	for _opt in bat eza fd ripgrep zoxide; do
		${ELEVATE} pkg_add -I "${_opt}" 2> "/dev/null" || true
	done
elif command -v winget.exe > "/dev/null" 2>&1; then
	winget.exe install --id eza-community.eza --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	winget.exe install --id sharkdp.bat --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	winget.exe install --id BurntSushi.ripgrep.MSVC --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	winget.exe install --id sharkdp.fd --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	winget.exe install --id ajeetdsouza.zoxide --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	winget.exe install --id Fastfetch-cli.Fastfetch --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
else
	_ui_err "Gerenciador de pacotes não suportado."
	exit 1
fi

_ui_ok "Utilitários de terminal instalados com sucesso!"
