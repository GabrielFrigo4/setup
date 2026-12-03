# 🐡 OpenBSD Provisioning Recipes

> Receitas modulares e portáteis para provisionamento de estações de trabalho e servidores em **OpenBSD** (`pkg_add`, `doas`, `rcctl`, `xenodm`).

---

## 📂 Catálogo Categorizado

| Categoria      | Receita                                              | Descrição                                                               |
| :------------- | :--------------------------------------------------- | :---------------------------------------------------------------------- |
| **`common/`**  | [`common/system/doas.sh`](common/system/doas.sh)     | Configuração validada de `/etc/doas.conf` com `doas -C` (`0600`)        |
| **`common/`**  | [`common/system/sysctl.sh`](common/system/sysctl.sh) | Tunables portáteis de descritores e processos em `/etc/sysctl.conf`     |
| **`desktop/`** | [`desktop/system/base.sh`](desktop/system/base.sh)   | Pacotes essenciais via `pkg_add` (`zsh`, `git`, `got`, CLI e editores)  |
| **`desktop/`** | [`desktop/gui/xenodm.sh`](desktop/gui/xenodm.sh)     | Habilitação de `xenodm`, `apmd` e `messagebus` via `rcctl` e base X11   |
| **`desktop/`** | [`desktop/all.sh`](desktop/all.sh)                   | Orquestrador completo do desktop OpenBSD                                |
| **`server/`**  | [`server/base.sh`](server/base.sh)                   | Baseline enxuto headless para servidores OpenBSD (`git`, `got`, `tmux`) |

---

## 🚀 Como Executar

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=openbsd-desktop
```
