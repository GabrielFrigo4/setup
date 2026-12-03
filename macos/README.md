# 🍎 macOS Provisioning Recipes

> Receitas modulares para provisionamento de estações **macOS** (Apple Silicon e Intel) via Xcode Command Line Tools e **Homebrew**.

---

## 📂 Catálogo Categorizado

| Receita                                  | Descrição                                                       |
| :--------------------------------------- | :-------------------------------------------------------------- |
| [`bootstrap-brew.sh`](bootstrap-brew.sh) | Verifica/instala Xcode CLT e Homebrew (`/opt/homebrew` / Intel) |
| [`all.sh`](all.sh)                       | Orquestrador completo do ambiente macOS via `brew` e `common/`  |

---

## 🚀 Como Executar

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=macos-desktop
```
