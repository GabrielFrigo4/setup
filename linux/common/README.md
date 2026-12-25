# 🌐 Linux Common — Catálogo de Receitas Universais

> Receitas base compartilhadas entre todas as distribuições Linux (Fedora, Arch Linux, Debian, Ubuntu, Rocky Linux).

---

## 🎯 Finalidade

Esta pasta centraliza as receitas de infraestrutura de sistema, ferramentas e segurança que são **universais para qualquer distribuição Linux**, independentemente do ambiente (Desktop, Servidor, WSL2 ou Container).

> ℹ️ **Containers de Sistema & Aplicação:** As receitas de Incus, Podman e Docker residem no pilar dedicado [`../container/`](../container/README.md).

---

## 📂 Catálogo de Receitas

| Categoria       | Receita                                                                    | Descrição                                                                      |
| :-------------- | :------------------------------------------------------------------------- | :----------------------------------------------------------------------------- |
| **`system/`**   | [`system/swap.sh`](system/swap.sh)                                         | Alocação de 2GB de Swap e `vm.swappiness=10` (Agnóstico de SO)                 |
| **`system/`**   | [`system/console.sh`](system/console.sh)                                   | Fonte Spleen dinâmica e cursor estático para TTY Linux (`vconsole.conf`, GRUB) |
| **`system/`**   | [`../../common/system/nopass.sh`](../../common/system/nopass.sh)           | Elevação com `doas` e `sudo` sem senha para desktop/workstation (`0440`)       |
| **`system/`**   | [`system/flatpak.sh`](system/flatpak.sh)                                   | Instalação universal de Flatpak e integração com o repositório Flathub         |
| **`security/`** | [`security/firewall.sh`](security/firewall.sh)                             | Regras de portas 22, 80 e 443 para `firewalld`, `ufw` e `iptables`             |
| **`security/`** | [`../../common/security/wireshark.sh`](../../common/security/wireshark.sh) | Instalação do Wireshark e permissões de captura não-root                       |
| **`tools/`**    | [`tools/antigravity.sh`](tools/antigravity.sh)                             | Instalação do Antigravity IDE & CLI com lançador `.desktop` universal          |
| **`tools/`**    | [`tools/antigravity-app.sh`](tools/antigravity-app.sh)                     | Instalação XDG do Antigravity App (AppImage com auto-update, sem conflito IDE) |
| **`tools/`**    | [`tools/antigravity-remote.sh`](tools/antigravity-remote.sh)               | Daemon `systemd --user` headless de controle remoto do `agy` com `linger`      |

---

## 🚀 Como Executar (Clone Soberano)

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/linux/common/system/console.sh"
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/linux/common/system/flatpak.sh"
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/linux/common/tools/antigravity.sh"
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/linux/common/tools/antigravity-app.sh"
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/linux/common/tools/antigravity-remote.sh"
```
