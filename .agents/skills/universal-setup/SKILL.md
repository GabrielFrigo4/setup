---
name: universal-setup
description: >-
    ATIVE ao criar, refatorar ou auditar receitas do Universal Setup: pacotes em
    pkg/dnf/apt/pacman/brew/pkgin/pkg_add/winget, quirks de hardware em hosts/,
    VMs e containers (common/vm/_vm, Incus, Podman, Jails, Bhyve) ou padrão Clean Host.
---

# Universal Setup — Runbook de Desenvolvimento e Infraestrutura

Este guia orienta a evolução e auditoria do repositório `Setup` sob o modelo **Clone Soberano (`bootstrap.sh`) + Clean Host + Separação `hosts/`**.

## 1. Mapeamento de Camadas

| Camada                   | Diretório             | Papel e Responsabilidade                                              | Exemplos                                                |
| :----------------------- | :-------------------- | :-------------------------------------------------------------------- | :------------------------------------------------------ |
| **Núcleo**               | `core/`               | Bibliotecas internas (`detect`, `elevate`, `pkg`, `perms`, `ui`)      | `core/detect.sh`, `core/pkg.sh`                         |
| **Hardware Opt-In**      | `hosts/`              | Quirks físicos isolados por máquina (GPU, NIC, Wi-Fi, áudio, ACPI)    | `hosts/vostro3520-freebsd.sh`                           |
| **Multiplataforma**      | `common/`             | Receitas universais e núcleo VM Python stdlib (`common/vm/_vm/`)      | `common/cli/core.sh`, `common/vm/vm-create.sh`          |
| **Linux Base e Server**  | `linux/`              | Receitas portáteis para Red Hat, Arch, Debian, WSL2 e containers      | `linux/desktop/fedora/desktop/gnome.sh`, `podman.sh`    |
| **FreeBSD e Hypervisor** | `freebsd/`            | FreeBSD portátil, KDE Plasma Wayland, Jails, Bastille, Podman e Bhyve | `freebsd/desktop/system/system.sh`, `bhyve.sh`          |
| **OpenBSD e NetBSD**     | `openbsd/`, `netbsd/` | Receitas nativas via `pkg_add`/`doas`/`xenodm` e `pkgin`/`pkgsrc`     | `openbsd/desktop/all.sh`, `netbsd/desktop/all.sh`       |
| **macOS (Darwin)**       | `macos/`              | Bootstrap Xcode CLT + Homebrew e bundle desktop via `brew`            | `macos/bootstrap-brew.sh`, `macos/all.sh`               |
| **Windows e MSYS2**      | `windows/`            | `winget.json`, `scoop.cmd`, `setup.ps1`, registro/Hyper-V e MSYS2     | `windows/native/security/ghidra.cmd`, `msys2/system.sh` |

## 2. Invariantes Arquiteturais

1. **Clone Soberano (`bootstrap.sh`):** bootstrap em `~/.local/share/setup` (`${SETUP_DIR}`) com auto-cura de permissões (`core/perms.sh`) e despacho via `setup.sh`.
2. **Idempotência e Clean-Break:** receitas reexecutáveis sem duplicações ou shims legados; hardware específico não vaza para `freebsd/` ou `linux/`.
3. **Orçamento e estilo POSIX:** `#!/usr/bin/env sh`, `set -eu`, UI via `core/ui.sh`, zero comentários narrativos, `8` a `128` linhas (teto `256`).
4. **Escapes ANSI e quoting:** em scripts `sh` universais (`dash`/OpenBSD `ksh`), gere ESC via `awk 'BEGIN { printf "%c", 27 }'` e `printf` (em contextos interativos, `$'\e'` ou `\x1b`); não use notação octal em escapes. Sempre use `"${VAR}"` e `> "/dev/null" 2>&1`.
5. **Elevação segura:** verifique existência de `/etc/doas.conf`, `/usr/local/etc/doas.conf` ou `/usr/pkg/etc/doas.conf` antes de selecionar `doas` no lugar de `sudo`.
6. **Flatpak não-interativo:** use `--assumeyes --noninteractive` e garanta `XDG_DATA_DIRS` coerente para `--system` e `--user`.
7. **Consoles virtuais TTY (Spleen e cursor estático):**
    - Spleen: `spleen-8x16` (`<1080p`), `spleen-12x24` (`1080p`), `spleen-16x32` (`1440p`), `spleen-32x64` (`>=2160p`).
    - Linux `fbcon`: `vt.cur_default=0xee10` (`60944`), `/etc/issue` com `\x1b%G\x1b[?16;238;0c`, paleta DAC `\x1b]P0`..`\x1b]PF` e init neutro (`systemd`, `udev`, `OpenRC`, `SysVinit`).
    - FreeBSD: serviço `vt_autofont` em `/usr/local/etc/rc.d/` e `kern.vt.enable_bell=0`.
8. **Hotfixes temporários (`<os>/hotfix/`):** padronizados na raiz de todos os 7 sistemas (`freebsd/hotfix/`, `linux/hotfix/`, `macos/hotfix/`, `windows/hotfix/`, `openbsd/hotfix/`, `netbsd/hotfix/`, `illumos/hotfix/`). Toda mitigação de bug upstream exige: (1) PR/commit/Phabricator upstream explícito, (2) guarda de versão no-op após a versão corrigida, (3) rollback nativo do SO, (4) Sunset registrado em `TODO.md` e (5) isolamento em `Setup` (não vazar workarounds específicos de SO para `Shell`).

### Armadilhas Conhecidas (FreeBSD e Auditores)

- **Rede FreeBSD (`rtsol`/`rtsold`/`devd`):** `ifconfig_<if>_ipv6="inet6 accept_rtadv"` trava o boot sem cabo via `rtsol` síncrono; `rtsold` força `IFF_UP` em toda interface passada via argv (gerencie `rtsold` só na interface ativa com `inet6 auto_linklocal` e `background_dhclient="YES"`). `devd -d` falha com `Device busy` se `devd` estiver ativo.
- **Console `vt(4)` (`teken`) e `ly`:** `vt(4)` aceita apenas SGR 8/16/256 cores (`ly` requer `full_color = false`); `/etc/gettytab` exige continuação `\<newline>` (`cgetent(3)`); evite `kill -HUP 1` ao ajustar `/etc/ttys` em sessão Wayland ativa.
- **Higiene FreeBSD:** ZVOL de swap com `org.freebsd:swap=on` já é montado pelo ZFS (não duplicar no `/etc/fstab`); edições em `/etc/login.conf` exigem `cap_mkdb /etc/login.conf`; serviços ruidosos (`ly`, `ollama`) registram rotação em `/usr/local/etc/newsyslog.conf.d/`.
- **Auditores e portabilidade BSD:** `comments.py` e `syntax.py` validam inclusive heredocs em `.sh` (zero `#` narrativos e `"/dev/null"` entre aspas); prefira escrita atômica `mktemp` + `cp` em vez de `sed -i`.

## 3. Quality Gates

```sh
make format
make ci
git diff --check
```
