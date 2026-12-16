---
description: Regras de engenharia, Clean Host, idempotência, prioridade de pacotes e permissões do repositório Universal Setup.
globs: "**/*"
always_on: true
---

# Universal Setup — Regras de Engenharia

Estas diretrizes aplicam-se a qualquer modificação no repositório `Setup`. Consulte `ENVIRONMENT.md` e `PRINCIPLES.md` na raiz do hub `Environment` para a arquitetura completa do [Quarteto de Produtividade](https://github.com/GabrielFrigo4/environment).

## 1. Clone Soberano, Clean Host e Idempotência

- **Clone Soberano:** [`bootstrap.sh`](../../bootstrap.sh) clona/atualiza `Setup` em `${SETUP_DIR:-${XDG_DATA_HOME:-${HOME}/.local/share}/setup}`, aplica `0755` e invoca [`setup.sh`](../../setup.sh) usando `core/` (`detect.sh`, `elevate.sh`, `pkg.sh`, `perms.sh`, `ui.sh`).
- **Clean Host:** receitas portáteis em `freebsd/` e `linux/` instalam apenas base, desktop e virtualização; quirks de máquina física ficam isolados em `hosts/` (opt-in) e ferramentas pesadas em `dev-host`.
- **Idempotência:** reexecutar qualquer receita deve produzir o mesmo estado final sem duplicar linhas, links ou gerar erros de arquivo existente.
- **Decisões intencionais (host FreeBSD):** em `hosts/vostro3520-freebsd.sh`, manter `devd` + `/usr/local/sbin/net-auto-switch` com pin `/var/run/net-switch.pin` (`re > wlan > wifibox > ue`) no lugar de `lagg0`, e `VOSTRO_WIFI_BACKEND=wifibox` em `10.254.0.0/24` com alternância O(1) para `native`. Não refatorar para `lagg0` nem remover `native`.

## 2. Template Canônico de Receitas (POSIX `sh`)

Toda receita usa cabeçalho de 64 hífens e bibliotecas `core/`:

```sh
#!/usr/bin/env sh
# ----------------------------------------------------------------
# Recipe: [Nome do Software / Funcionalidade]
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"

_ui_step "Configurando [Nome]..."

_ui_ok "[Nome] configurado com sucesso!"
```

## 3. Priorização de Pacotes e Paradigma `common/`

- **`common/` (multi-OS):** toda ferramenta multiplataforma reside em `common/<categoria>/<ferramenta>.sh` usando `core/pkg.sh` (`_pkg_update`, `_pkg_install`) ou a cascata: `pkg` (FreeBSD) → `dnf` (Red Hat/Fedora) → `apt` (Debian/Devuan/Ubuntu) → `pacman` (MSYS2 UCRT64/Arch) → `apk`/`zypper`/`xbps-install` → `brew` (macOS) → `pkgin` (NetBSD/illumos) → `pkg_add` (OpenBSD) → `winget.exe` (Windows).
- **Lógica complexa:** prefira módulos Python stdlib com wrappers POSIX finos (ex.: `common/vm/_vm/`) e `flua` no FreeBSD.
- **Pastas por SO (`linux/`, `freebsd/`, `openbsd/`, `netbsd/`, `macos/`, `windows/`, `hosts/`):** reservadas a particularidades de SO ou hardware (`hosts/`).
- **Linux exclusivo (`linux/`):** `dnf` (Red Hat) → `apt` (Debian) → `pacman` (Arch), via `DETECTED_DISTRO_FAMILY`.
- **FreeBSD `pkg`:** use sempre a origem canônica do port (`<categoria>/<nome>`, ex.: `devel/py-sysctl`, `devel/uv`), nunca versões fixas de runtime.

## 4. Flags Longas, Permissões e Comentários

- Prefira flags longas autoexplicativas: `apt install --yes`, `dnf install --assumeyes`, `pkg install --yes`, `pacman -S --needed --noconfirm`, `flatpak install --assumeyes --noninteractive`, `npm install --global`, `usermod --append --groups`, `winget.exe install --id ... --accept-package-agreements --accept-source-agreements`.
- **Orçamento e comentários:** `8` a `128` linhas (teto `256`); cabeçalho de 64 hífens (L2–L4); réguas de 32 colunas em MAIÚSCULO sem parênteses; zero comentários narrativos; docstrings formais preservados em Python.
- **Permissões e EOL:** `0755` para executáveis, `.githooks/*` e `.scripts/audit/*.py`; `0644` para configs, `.cmd`, `.ps1`, `.reg` e `.md`. Aspas em `> "/dev/null" 2>&1`. LF em `.sh`, `.md`, `.py`, `.json`, `.yml`; CRLF em `.cmd`, `.ps1`, `.reg`.

## 5. Runtimes, Inits e Checklist

- **FreeBSD:** `/usr/local/etc/rc.d/` com `/etc/rc.subr`, `sysrc`, `vidcontrol`, `vt(4)`.
- **Linux com systemd:** drop-ins em `/etc/systemd/system/*.d/`, `systemctl daemon-reload`, `localectl`.
- **Linux sem systemd (Devuan):** `/etc/udev/rules.d/`, OpenRC `/etc/init.d/`, SysVinit LSB, `console-setup`.
- **OpenBSD / NetBSD:** `openbsd/` (`pkg_add`, `doas -C`, `rcctl`/`xenodm`) e `netbsd/` (`pkgin`, `pkgsrc`, `/usr/pkg/etc/doas.conf`, `wscons`).
- **Validação antes de concluir:** `make format`, `make ci` (`test` + `audit` com 10/10 módulos aprovados) e `git diff --check`.
