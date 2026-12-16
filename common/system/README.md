# ⚙️ System Hardening & Persistence Policies

> Receitas transversais de políticas de privilégio, persistência e endurecimento de sistema operacional.

---

## 🎯 Finalidade

Esta pasta concentra receitas de ajuste de políticas administrativas (como regras de elevação sem senha para grupos autorizados, persistência de configuração e modo estrito) compartilhadas entre ambientes UNIX. No illumos (`SunOS`), o `pkg` do FreeBSD não é acionado: o grupo padrão é `staff` e `doas` é ignorado em favor de `pfexec`/`sudo` quando instalado.

---

## 📂 Catálogo de Arquivos

| Arquivo                    | Plataforma                           | Descrição                                                                              |
| :------------------------- | :----------------------------------- | :------------------------------------------------------------------------------------- |
| [`nopass.sh`](nopass.sh)   | UNIX (Linux / BSD / macOS / illumos) | Configura elevação `doas`/`sudo` sem senha para o administrador                        |
| [`persist.sh`](persist.sh) | UNIX (Linux / BSD / macOS / illumos) | Configura persistência de sessão e remove `90-cloud-init-users` do `sudoers.d`         |
| [`strict.sh`](strict.sh)   | UNIX (Linux / BSD / macOS / illumos) | Aplica políticas estritas (senha sempre) e remove `90-cloud-init-users` do `sudoers.d` |

---

## 🚀 Como Executar (Clone Soberano)

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/system/nopass.sh"
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/system/persist.sh"
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/system/strict.sh"
```
