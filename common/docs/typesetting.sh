#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Document Processing & Typesetting Tools
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_has_tex_pkg() {
	command -v kpsewhich > "/dev/null" 2>&1 && kpsewhich "$1" > "/dev/null" 2>&1
}

_is_msys2() {
	[ -n "${MSYSTEM-}" ] && return 0
	case "$(uname -s 2> "/dev/null" || true)" in
		MINGW*|MSYS*) return 0 ;;
		*) return 1 ;;
	esac
}

_toolchain_ready() {
	for _bin in pandoc lualatex pdfinfo pdftoppm djvutxt ddjvu gs qpdf typst; do
		command -v "${_bin}" > "/dev/null" 2>&1 || return 1
	done
	for _pkg in lua-widow-control.sty Inter-Regular.otf circuitikz.sty algorithm2e.sty; do
		_has_tex_pkg "${_pkg}" || return 1
	done
	if ! _is_msys2; then
		command -v pdftk > "/dev/null" 2>&1 || return 1
		pkg-config --exists poppler-glib libpng > "/dev/null" 2>&1 || return 1
	fi
	return 0
}

if _toolchain_ready; then
	_ui_ok "Toolchain de editoração (LuaLaTeX, Inter, Poppler, DjVu, Ghostscript, qpdf, Typst) já instalada."
	exit 0
fi

_ui_step "Instalando TeX Live completo, Pandoc, Poppler, DjVu, Ghostscript, qpdf e Typst..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install -y \
		textproc/hs-pandoc \
		print/texlive-full \
		print/texlive-texmf \
		textproc/typst \
		print/pdftk \
		print/qpdf \
		print/ghostscript10 \
		graphics/poppler-utils \
		graphics/djvulibre \
		graphics/poppler-glib \
		devel/autoconf \
		devel/automake \
		graphics/png
elif command -v dnf > "/dev/null" 2>&1; then
	${ELEVATE} dnf install --assumeyes \
		pandoc \
		texlive-scheme-basic \
		texlive-collection-luatex \
		texlive-collection-latexrecommended \
		texlive-collection-latexextra \
		texlive-collection-fontsrecommended \
		texlive-collection-fontsextra \
		texlive-collection-pictures \
		texlive-collection-mathscience \
		texlive-collection-langportuguese \
		texlive-collection-langenglish \
		texlive-collection-plaingeneric \
		texlive-latexmk \
		ghostscript \
		qpdf \
		pdftk \
		poppler-utils \
		djvulibre \
		poppler-glib-devel \
		autoconf \
		automake \
		libpng-devel 2> "/dev/null" || true
elif command -v apt > "/dev/null" 2>&1; then
	${ELEVATE} apt update -qq 2> "/dev/null" || true
	${ELEVATE} apt install --yes \
		pandoc \
		texlive-luatex \
		texlive-latex-recommended \
		texlive-latex-extra \
		texlive-fonts-recommended \
		texlive-fonts-extra \
		texlive-pictures \
		texlive-science \
		texlive-lang-portuguese \
		texlive-lang-english \
		texlive-plain-generic \
		fonts-texgyre \
		fonts-roboto \
		fonts-dejavu-core \
		fonts-liberation \
		lmodern \
		latexmk \
		ghostscript \
		qpdf \
		pdftk \
		poppler-utils \
		djvulibre-bin \
		libpoppler-glib-dev \
		autoconf \
		automake \
		libpng-dev 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	if _is_msys2; then
		pacman --needed --noconfirm -S \
			mingw-w64-ucrt-x86_64-poppler \
			mingw-w64-ucrt-x86_64-djvulibre \
			mingw-w64-ucrt-x86_64-ghostscript \
			mingw-w64-ucrt-x86_64-qpdf \
			mingw-w64-ucrt-x86_64-texlive-core \
			mingw-w64-ucrt-x86_64-texlive-luatex \
			mingw-w64-ucrt-x86_64-texlive-latex-recommended \
			mingw-w64-ucrt-x86_64-texlive-latex-extra \
			mingw-w64-ucrt-x86_64-texlive-fonts-recommended \
			mingw-w64-ucrt-x86_64-texlive-fonts-extra \
			mingw-w64-ucrt-x86_64-texlive-pictures \
			mingw-w64-ucrt-x86_64-texlive-science \
			mingw-w64-ucrt-x86_64-texlive-lang-portuguese \
			mingw-w64-ucrt-x86_64-texlive-lang-english \
			mingw-w64-ucrt-x86_64-texlive-plain-generic \
			mingw-w64-ucrt-x86_64-texlive-extra-utils \
			mingw-w64-ucrt-x86_64-typst
		if ! command -v pandoc > "/dev/null" 2>&1 && command -v winget.exe > "/dev/null" 2>&1; then
			winget.exe install --id JohnMacFarlane.Pandoc --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
		fi
	else
		${ELEVATE} pacman -S --needed --noconfirm \
			pandoc-cli \
			texlive-basic \
			texlive-luatex \
			texlive-latexrecommended \
			texlive-latexextra \
			texlive-fontsrecommended \
			texlive-fontsextra \
			texlive-pictures \
			texlive-mathscience \
			texlive-langportuguese \
			texlive-langenglish \
			texlive-plaingeneric \
			texlive-binextra \
			typst \
			ghostscript \
			qpdf \
			pdftk \
			poppler \
			djvulibre \
			poppler-glib \
			autoconf \
			automake \
			libpng 2> "/dev/null" || true
	fi
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache poppler-utils djvulibre ghostscript qpdf 2> "/dev/null" || true
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install pandoc poppler-tools djvulibre ghostscript qpdf 2> "/dev/null" || true
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy pandoc poppler-utils djvulibre ghostscript qpdf 2> "/dev/null" || true
elif command -v brew > "/dev/null" 2>&1; then
	brew install pandoc typst poppler djvulibre ghostscript qpdf
elif command -v pkgin > "/dev/null" 2>&1; then
	for _opt in pandoc poppler-utils djvulibre ghostscript qpdf; do
		${ELEVATE} pkgin -y install "${_opt}" 2> "/dev/null" || true
	done
elif command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add -I \
		pandoc \
		poppler-utils \
		djvulibre \
		ghostscript \
		qpdf 2> "/dev/null" || true
elif command -v winget.exe > "/dev/null" 2>&1; then
	winget.exe install --id JohnMacFarlane.Pandoc --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	winget.exe install --id Typst.Typst --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
else
	_ui_err "Gerenciador de pacotes não suportado."
	exit 1
fi

sh "${_setup_root}/common/docs/typst.sh"

_ui_ok "Ferramentas de documentos instaladas com sucesso!"
