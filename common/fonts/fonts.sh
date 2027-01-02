#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Common System, Editorial (Inter/DejaVu) & Nerd Fonts
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

FONTS_DIR="${HOME}/.local/share/fonts"

_has_inter() {
	if ls "${FONTS_DIR}"/Inter*.otf "${FONTS_DIR}"/Inter*.ttf > "/dev/null" 2>&1; then
		return 0
	fi
	if command -v fc-list > "/dev/null" 2>&1 && fc-list : family 2> "/dev/null" | grep -Eq '^Inter$'; then
		return 0
	fi
	return 1
}

if [ -f "${FONTS_DIR}/MesloLGS NF Regular.ttf" ] && \
	ls "${FONTS_DIR}"/JetBrainsMono* > "/dev/null" 2>&1 && \
	ls "${FONTS_DIR}"/RobotoMono* > "/dev/null" 2>&1 && \
	_has_inter; then
	_ui_ok "Fontes editoriais (Inter/DejaVu) e Nerd Fonts já instaladas."
	exit 0
fi

_ui_step "Instalando fontes Liberation, DejaVu, Inter e Nerd Fonts..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install --yes x11-fonts/liberation-fonts-ttf x11-fonts/dejavu
	${ELEVATE} pkg install --yes x11-fonts/inter 2> "/dev/null" || true
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes liberation-fonts dejavu-sans-mono-fonts
	${ELEVATE} dnf install --assumeyes rsms-inter-fonts 2> "/dev/null" || true
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt install --yes fonts-liberation fonts-dejavu-core
	${ELEVATE} apt install --yes fonts-inter 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	${ELEVATE} pacman --sync --needed --noconfirm ttf-liberation ttf-dejavu
	${ELEVATE} pacman --sync --needed --noconfirm inter-font 2> "/dev/null" || true
fi

mkdir -p "${FONTS_DIR}"

_TMP_BASE="${TMPDIR:-${TEMP:-${TMP:-/tmp}}}"
[ -d "${_TMP_BASE}" ] || _TMP_BASE="/tmp"
_TMP_DIR="$(mktemp -d "${_TMP_BASE%/}/fonts.XXXXXX" 2> "/dev/null" || mktemp -d 2> "/dev/null" || true)"
[ -n "${_TMP_DIR}" ] && [ -d "${_TMP_DIR}" ] || { _ui_err "Falha ao criar diretório temporário em ${_TMP_BASE}."; exit 1; }
trap '[ -n "${_TMP_DIR:-}" ] && rm -rf -- "${_TMP_DIR}"' EXIT INT TERM

if ! _has_inter && command -v curl > "/dev/null" 2>&1 && command -v unzip > "/dev/null" 2>&1; then
	_inter_url="$(curl -fsSL "https://api.github.com/repos/rsms/inter/releases/latest" 2> "/dev/null" | grep -oE 'https://[^"]+Inter-[^"]+\.zip' | head -n 1 || true)"
	if [ -n "${_inter_url}" ]; then
		_ui_sub "Baixando fonte oficial Inter (rsms/inter)..."
		if curl -fsSL -o "${_TMP_DIR}/Inter.zip" "${_inter_url}" 2> "/dev/null"; then
			unzip -qo "${_TMP_DIR}/Inter.zip" "extras/otf/Inter-*.otf" -d "${_TMP_DIR}/inter" 2> "/dev/null" || true
			find "${_TMP_DIR}/inter" -type f -name "Inter-*.otf" -exec cp -f {} "${FONTS_DIR}/" \; 2> "/dev/null" || true
		fi
	fi
fi

if ! ls "${FONTS_DIR}"/RobotoMono* > "/dev/null" 2>&1; then
	_ui_sub "Baixando RobotoMono Nerd Font..."
	curl -fsSL -o "${_TMP_DIR}/RobotoMono.zip" "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/RobotoMono.zip"
	unzip -qo "${_TMP_DIR}/RobotoMono.zip" -d "${FONTS_DIR}"
	rm -f "${FONTS_DIR}/LICENSE.txt" "${FONTS_DIR}/README.md"
fi

if ! ls "${FONTS_DIR}"/JetBrainsMono* > "/dev/null" 2>&1; then
	_ui_sub "Baixando JetBrainsMono Nerd Font..."
	curl -fsSL -o "${_TMP_DIR}/JetBrainsMono.zip" "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip"
	unzip -qo "${_TMP_DIR}/JetBrainsMono.zip" -d "${FONTS_DIR}"
	rm -f "${FONTS_DIR}/OFL.txt" "${FONTS_DIR}/README.md"
fi

if [ ! -f "${FONTS_DIR}/MesloLGS NF Regular.ttf" ]; then
	_ui_sub "Baixando MesloLGS Nerd Fonts..."
	for _style in "Regular" "Bold" "Italic" "Bold%20Italic"; do
		case "${_style}" in
			"Bold%20Italic") _name="MesloLGS NF Bold Italic.ttf" ;;
			*) _name="MesloLGS NF ${_style}.ttf" ;;
		esac
		curl -fsSL -o "${FONTS_DIR}/${_name}" \
			"https://github.com/romkatv/powerlevel10k-media/raw/master/MesloLGS%20NF%20${_style}.ttf" || true
	done
fi

rm -rf -- "${_TMP_DIR}"
trap - EXIT INT TERM

if command -v fc-cache > "/dev/null" 2>&1; then
	fc-cache -f "${FONTS_DIR}" 2> "/dev/null" || true
fi

_ui_ok "Fontes instaladas e cache atualizado com sucesso!"
