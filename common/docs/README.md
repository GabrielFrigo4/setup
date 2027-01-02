# 📄 Common Document & Typesetting Tools

> Receitas universais em POSIX Shell para editoração, conversão de formatos e documentos.

---

## 🎯 Finalidade

Esta pasta centraliza ferramentas de documentação técnica, tipografia e processamento de arquivos: **TeX Live completo** (`LuaLaTeX`, `lua-widow-control`, `Inter`, `circuitikz`, `pgfplots`, `algorithm2e`, idiomas `pt`/`en`), **Poppler**, **DjVuLibre**, **Ghostscript**, **qpdf**, **Pandoc**, **PDFtk** e **Typst**.

---

## 📂 Catálogo de Arquivos

| Arquivo / Receita                  | Descrição                                                                      | Plataforma                                  |
| :--------------------------------- | :----------------------------------------------------------------------------- | :------------------------------------------ |
| [`typesetting.sh`](typesetting.sh) | Toolchain completa (TeX Live, Poppler, DjVu, Ghostscript, qpdf, Pandoc, PDFtk) | Linux / FreeBSD / macOS / WSL / MSYS2 / Win |
| [`typst.sh`](typst.sh)             | Provisionamento universal do Typst CLI                                         | Linux / FreeBSD / MSYS2 / Windows           |

---

## 🚀 Como Executar (Clone Soberano)

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/docs/typesetting.sh"
```
