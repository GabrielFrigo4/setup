#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: Universal Document Processing & Typesetting Tools
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

if command -v pandoc > "/dev/null" 2>&1 && \
	command -v pdftk > "/dev/null" 2>&1 && \
	command -v ddjvu > "/dev/null" 2>&1 && \
	pkg-config --exists poppler-glib libpng > "/dev/null" 2>&1 && \
	command -v typst > "/dev/null" 2>&1; then
	_ui_ok "Ferramentas de diagramação (Pandoc, PDFtk, DjVu, PDF-Tools, Typst) já instaladas."
	exit 0
fi

_ui_step "Instalando Pandoc, TeX Live, PDFtk, DjVu, Typst e dependências do PDF-Tools..."

if command -v pkg > "/dev/null" 2>&1; then
	${ELEVATE} pkg install -y \
		textproc/hs-pandoc \
		print/texlive-full \
		print/texlive-texmf \
		textproc/typst \
		print/pdftk \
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
		texlive-collection-plaingeneric \
		texlive-latexmk \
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
		texlive-latex-extra \
		texlive-lang-portuguese \
		texlive-plain-generic \
		fonts-texgyre \
		fonts-roboto \
		fonts-dejavu-core \
		latexmk \
		pdftk \
		poppler-utils \
		djvulibre-bin \
		libpoppler-glib-dev \
		autoconf \
		automake \
		libpng-dev 2> "/dev/null" || true
elif command -v pacman > "/dev/null" 2>&1; then
	if [ -n "${MSYSTEM-}" ]; then
		pacman --needed --noconfirm -S \
			mingw-w64-ucrt-x86_64-pandoc \
			mingw-w64-ucrt-x86_64-poppler \
			mingw-w64-ucrt-x86_64-djvulibre \
			mingw-w64-ucrt-x86_64-texlive-luatex \
			mingw-w64-ucrt-x86_64-texlive-plain-generic \
			mingw-w64-ucrt-x86_64-typst 2> "/dev/null" || true
	else
		${ELEVATE} pacman -S --needed --noconfirm \
			pandoc-cli \
			texlive-basic \
			texlive-luatex \
			texlive-plaingeneric \
			texlive-binextra \
			typst \
			pdftk \
			poppler \
			djvulibre \
			poppler-glib \
			autoconf \
			automake \
			libpng 2> "/dev/null" || true
	fi
elif command -v apk > "/dev/null" 2>&1; then
	${ELEVATE} apk add --no-cache poppler-utils djvulibre 2> "/dev/null" || true
elif command -v zypper > "/dev/null" 2>&1; then
	${ELEVATE} zypper --non-interactive install pandoc poppler-tools djvulibre 2> "/dev/null" || true
elif command -v xbps-install > "/dev/null" 2>&1; then
	${ELEVATE} xbps-install -Sy pandoc poppler-utils djvulibre 2> "/dev/null" || true
elif command -v brew > "/dev/null" 2>&1; then
	brew install pandoc typst poppler djvulibre
elif command -v pkgin > "/dev/null" 2>&1; then
	for _opt in pandoc poppler-utils djvulibre; do
		${ELEVATE} pkgin -y install "${_opt}" 2> "/dev/null" || true
	done
elif command -v pkg_add > "/dev/null" 2>&1; then
	${ELEVATE} pkg_add -I \
		pandoc \
		poppler-utils \
		djvulibre 2> "/dev/null" || true
elif command -v winget.exe > "/dev/null" 2>&1; then
	winget.exe install --id JohnMacFarlane.Pandoc --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
	winget.exe install --id Typst.Typst --accept-package-agreements --accept-source-agreements 2> "/dev/null" || true
else
	_ui_err "Gerenciador de pacotes não suportado."
	exit 1
fi

sh "${_setup_root}/common/docs/typst.sh"

_ui_ok "Ferramentas de documentos instaladas com sucesso!"
