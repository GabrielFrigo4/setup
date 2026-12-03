# 🚩 NetBSD Provisioning Recipes

> Receitas modulares e portáteis para provisionamento de estações de trabalho e servidores em **NetBSD** (`pkgin`, `pkgsrc`, `doas`, `sysctl`).

---

## 📂 Catálogo Categorizado

| Categoria      | Receita                                              | Descrição                                                              |
| :------------- | :--------------------------------------------------- | :--------------------------------------------------------------------- |
| **`common/`**  | [`common/system/pkgin.sh`](common/system/pkgin.sh)   | Bootstrap e atualização do gerenciador binário `pkgin` (`pkgsrc`)      |
| **`common/`**  | [`common/system/doas.sh`](common/system/doas.sh)     | Configuração de `/usr/pkg/etc/doas.conf` e `/usr/pkg/etc/sudoers.d/`   |
| **`common/`**  | [`common/system/sysctl.sh`](common/system/sysctl.sh) | Tunables portáteis (`kern.maxfiles`, `kern.maxvnodes`)                 |
| **`desktop/`** | [`desktop/system/base.sh`](desktop/system/base.sh)   | Pacotes essenciais via `pkgin` (`zsh`, `git`, `got`, CLI e editores)   |
| **`desktop/`** | [`desktop/all.sh`](desktop/all.sh)                   | Orquestrador completo do desktop NetBSD                                |
| **`server/`**  | [`server/base.sh`](server/base.sh)                   | Baseline enxuto headless para servidores NetBSD (`git`, `got`, `tmux`) |

---

## 🚀 Como Executar

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=netbsd-desktop
```
