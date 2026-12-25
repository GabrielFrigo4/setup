# ☁️ Servidores Linux Headless

> Provisionamento minimalista de servidores Linux headless (Alpine OpenRC / Ubuntu / multi-distro).

---

## 🎯 Finalidade

Reúne as receitas base de servidores Linux headless (Alpine Linux com OpenRC/Caddy e Ubuntu) integradas às receitas universais em [`../common/`](../common/README.md) e políticas de elevação em [`../../common/system/`](../../common/system/README.md) através do perfil `--profile=server` em [`../../setup.sh`](../../setup.sh).

---

## 📂 Catálogo de Recursos

| Recurso                                                                | Tipo    | Descrição                                                                       |
| :--------------------------------------------------------------------- | :------ | :------------------------------------------------------------------------------ |
| **[`alpine.sh`](alpine.sh)**                                           | Receita | Baseline Alpine Linux 3.24/3.25 (`OpenRC`, `Caddy` + `setcap`, `iptables`, SSH) |
| **[`ubuntu.sh`](ubuntu.sh)**                                           | Receita | Baseline de servidor Ubuntu (`apt-clone`, `tmux`)                               |
| **[`../../common/system/persist.sh`](../../common/system/persist.sh)** | Receita | Elevação com `doas` e `sudo` com senha e persistência de sessão (`0440`)        |

---

## 🚀 Como Executar (Clone Soberano)

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=server
```
