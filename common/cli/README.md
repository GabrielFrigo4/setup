# 📟 Common Modern CLI Utilities

> Receitas universais em POSIX Shell para instalação de utilitários essenciais de terminal.

---

## 🎯 Finalidade

Esta pasta centraliza a instalação do runtime base **Python 3.11+** (`python-runtime.sh`), dos shells interativos (`shells.sh`) e de ferramentas modernas de linha de comando: **bat**, **eza**, **fd**, **ripgrep**, **zoxide**, **fastfetch**, **tmux** e **zellij**.

---

## 📂 Catálogo de Arquivos

| Arquivo / Receita                        | Descrição                                                                | Plataforma                                  |
| :--------------------------------------- | :----------------------------------------------------------------------- | :------------------------------------------ |
| [`python-runtime.sh`](python-runtime.sh) | Runtime Python 3 base multiplataforma (piso `3.11+`, resolução dinâmica) | Linux / BSD / illumos / macOS / MSYS2 / Win |
| [`core.sh`](core.sh)                     | Utilitários modernos de terminal (bat, eza, fd, ripgrep, fastfetch)      | Linux / FreeBSD / macOS / WSL / MSYS2 / Win |
| [`shells.sh`](shells.sh)                 | Shells interativos universais (`bash`, `zsh`, `fish`, `nu`) e login      | Linux / BSD / illumos / macOS / MSYS2 / Win |
| [`bookokrat.sh`](bookokrat.sh)           | Leitor TUI de livros EPUB, PDF e DjVu (`bookokrat`)                      | Linux / FreeBSD / Cargo                     |
| [`oci.sh`](oci.sh)                       | Oracle Cloud Infrastructure CLI (`oci`, zero versão fixa)                | Linux / FreeBSD / macOS / MSYS2 / Win       |
| [`multiplexers.sh`](multiplexers.sh)     | Suite unificada de multiplexadores de terminal (Tmux & Zellij)           | Linux / FreeBSD / macOS / WSL / MSYS2 / Win |
| [`tmux.sh`](tmux.sh)                     | Multiplexador clássico e resiliente tmux                                 | Linux / FreeBSD / macOS / WSL / MSYS2 / Win |
| [`zellij.sh`](zellij.sh)                 | Multiplexador moderno e orientado a layouts Zellij em Rust               | Linux / FreeBSD / macOS / WSL / Win         |

> `python-runtime.sh` exige o piso mínimo de compatibilidade `3.11+` sem fixar uma versão específica: instala sempre a versão `python3` padrão/mais recente do gerenciador de pacotes. No macOS, ignora `/usr/bin/python3` quando estiver abaixo de `3.11`, prioriza o binário do Homebrew (`brew install python`) e falha de forma explícita se apenas uma versão inferior permanecer disponível.

---

## 🚀 Como Executar (Clone Soberano)

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/cli/core.sh"
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/cli/multiplexers.sh"
```
