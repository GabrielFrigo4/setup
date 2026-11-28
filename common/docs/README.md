# 📄 Common Document & Typesetting Tools

> Receitas universais em POSIX Shell para editoração, conversão de formatos e documentos.

---

## 🎯 Finalidade

Esta pasta centraliza ferramentas de documentação técnica, tipografia e processamento de arquivos: **Pandoc**, **TeX Live**, **PDFtk** e **Typst**.

---

## 📂 Catálogo de Arquivos

| Arquivo / Receita                  | Descrição                                           | Plataforma                                  |
| :--------------------------------- | :-------------------------------------------------- | :------------------------------------------ |
| [`typesetting.sh`](typesetting.sh) | Ferramentas de editoração (Pandoc, TeX Live, PDFtk) | Linux / FreeBSD / macOS / WSL / MSYS2 / Win |
| [`typst.sh`](typst.sh)             | Provisionamento universal do Typst CLI              | Linux / FreeBSD / MSYS2 / Windows           |

---

## 🚀 Como Executar (Clone Soberano)

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/docs/typesetting.sh"
```
