# 🗺️ Roadmap & Status — Universal Setup

> **Status:** 🟢 **100% Operacional & Estável — Zero Pendências Ativas**
> Arquitetura **Clone Soberano (`bootstrap.sh`) + Clean Host + Separação `hosts/`**, biblioteca `core/pkg.sh`, unificação declarativa no Windows (`winget.json`) e receitas portáteis foram integralmente concluídas.

---

## 📊 Matriz de Maturidade

| Área                                 |   Status    | Cobertura / Estado                                                                                                                                                      |
| :----------------------------------- | :---------: | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Clone Soberano**                   | 🟢 Estável  | `bootstrap.sh` clona/atualiza em `~/.local/share/setup`, aplica `0755` e dispara `setup.sh`                                                                             |
| **Módulos Core (`core/`)**           | 🟢 Estável  | `detect.sh` (`DETECTED_DISTRO_FAMILY`), `elevate.sh`, `pkg.sh` (`_pkg_update`/`_pkg_install` + `scoop`/`pkg_add`/`pkgin`/`brew`), `perms.sh` e `ui.sh`                  |
| **Orquestrador (`setup.sh`)**        | 🟢 Estável  | 4 camadas e perfis (`base`, `desktop`, `openbsd-desktop`, `netbsd-desktop`, `macos-desktop`, `virtualization`, `dev-host`, `host`, `server`, `doctor`, `audit`, `test`) |
| **Hardware Isolado (`hosts/`)**      | 🟢 Estável  | Quirks físicos opt-in em `hosts/vostro3520-freebsd.sh` (Intel Alder Lake `< 15.2` / `>= 15.2`, `net-auto-switch`/`rtsold`)                                              |
| **Linux Provisioning**               | 🟢 Estável  | Famílias Debian (`debian`/`devuan`/`ubuntu`), Arch, Red Hat (`fedora`/`rhel`), Alpine, openSUSE, Void e WSL2                                                            |
| **BSDs (`FreeBSD/OpenBSD/NetBSD`)**  | 🟢 Estável  | FreeBSD (Plasma 6, ZFS, Jails, Bhyve), OpenBSD (`openbsd/` + `xenodm` + `doas`), NetBSD (`netbsd/` + `pkgin` + `doas`)                                                  |
| **macOS (`macos/`)**                 | 🟢 Estável  | `macos/bootstrap-brew.sh` e `macos/all.sh` integrados às receitas universais `common/` e Homebrew                                                                       |
| **Windows & MSYS2**                  | 🟢 Estável  | `winget.json` declarativo, `scoop.cmd` idempotente, `setup.ps1`, `registry/`, `hyper-v.cmd` e 7 receitas UCRT64 `_ui_*`                                                 |
| **ISOs Oficiais (`common/iso`)**     | 🟢 Estável  | Motor único `download.sh` com dispatch tabular e verificação criptográfica para 10 sistemas operacionais                                                                |
| **Stack VCS, Python, Java & Office** | 🟢 Estável  | `common/vcs/got.sh` (`got`/`tog`), `common/languages/{python,java}.sh` (OpenJDK), `common/office/office.sh` e `common/linters/`                                         |
| **Quality Gates & Doctor**           | 🟢 Aprovado | 9/9 auditores aprovados (incluindo `links.py`, `comments.py`, `skills.py`) e `doctor.sh` multiplataforma                                                                |

---

## 🛡️ Atributos Entregues

- **Modelo Clone Soberano + Clean Host:** Substituição definitiva do acoplamento antigo por `bootstrap.sh` (`~/.local/share/setup`) e orquestração em camadas em `setup.sh`.
- **Portabilidade FreeBSD & Regra `< 15.2`:** Remoção de quirks pessoais de `system.sh` e `sysctl.sh` para `hosts/vostro3520-freebsd.sh`, mantendo `"syslogd_flags=-ss"` e blindagem Intel Alder Lake automática por versão (`freebsd-version -u`).
- **Hardening PF Parametrizado no Bhyve:** Regras defensivas (`pflog`, `<bruteforce>`, `<lan_nets>`, `if-bound`, `syncookies adaptive`, `urpf-failed`, `graphics_listen="127.0.0.1"`) preservadas com autodetecção segura de `WIRED_IF`, `WIFI_IF`, `ZFS_POOL`, `VM_NET` e `JAIL_NET`.
- **Unificação Windows & MSYS2:** Manifesto declarativo `windows/native/pkg/winget.json` via `winget import`, `scoop.cmd` idempotente, atalhos PowerShell em `Start Menu\Programs\Custom`, consolidação de `.reg`/`hyper-v.cmd` em `windows/native/` e padronização `_ui_*` nos 7 scripts `windows/msys2/`.
- **Clean-Break de Fósseis & Redundâncias:** Expurgo de receitas obsoletas de banco de dados no host, frameworks individuais de editores, `choco.cmd`, scripts de servidor/conexão antigos e consolidação de 10 scripts ISO em `common/iso/download.sh`.
- **Suporte Multi-OS Ampliado & Game of Trees (`got`):** Adição de camadas nativas em [`openbsd/`](openbsd/README.md), [`netbsd/`](netbsd/README.md) e [`macos/`](macos/README.md), detecção por família Linux (`DETECTED_DISTRO_FAMILY` cobrindo base Debian, Arch, Red Hat, Alpine, openSUSE e Void) em [`core/detect.sh`](core/detect.sh), e receita universal [`common/vcs/got.sh`](common/vcs/got.sh) (`got`/`tog`).

---

## 📌 Backlog & Próximas Evoluções

- Garantir que o bootstrap/upgrade atualize o `prettier` global do host para alinhar o `.githooks/pre-commit` com a versão `latest` usada no CI.
- Monitorar estabilização upstream do `drm-612-kmod` no FreeBSD 15.2-RELEASE para validação contínua do ramo `>= 15.2` em `hosts/vostro3520-freebsd.sh`.

---

> [!TIP]
> Para detalhes sobre a arquitetura e convenções de engenharia, consulte o [PRINCIPLES.md](PRINCIPLES.md) e o [ENVIRONMENT.md](ENVIRONMENT.md).
