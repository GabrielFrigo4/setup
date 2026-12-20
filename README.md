# 📦 Universal Setup Environment

> Repositório público de provisionamento de sistema operacional, receitas atômicas de infraestrutura, drivers de hardware, containers e estações de trabalho limpas (_Clean Host_). Componente de sistema do **Quarteto de Produtividade**.

---

### 🏛️ O Quarteto de Produtividade

[![Setup](https://img.shields.io/badge/📦_Setup-Sistema_%26_Provisionamento-blue)](https://github.com/GabrielFrigo4/setup)
[![Shell](https://img.shields.io/badge/🐚_Shell-Terminal_Runtime-purple)](https://github.com/GabrielFrigo4/shell)
[![Vault](https://img.shields.io/badge/🔐_Vault-Cofre_Privado-red)](https://github.com/GabrielFrigo4/vault)
[![Profile](https://img.shields.io/badge/🎨_Profile-Dotfiles_%26_IA-green)](https://github.com/GabrielFrigo4/profile)

> 📖 **Arquitetura Unificada do Ecossistema:** Conheça a matriz completa de responsabilidades, ciclo de boot e segregação de privilégios em [ENVIRONMENT.md](ENVIRONMENT.md).
> 📜 **Princípios de Engenharia & Infraestrutura:** Conheça os 22 princípios de engenharia UNIX + Clean Code em [PRINCIPLES.md](PRINCIPLES.md).
> 🗺️ **Roadmap & Status do Projeto:** Acompanhe o planejamento e a matriz de status em [TODO.md](TODO.md).
> 🤝 **Guia de Contribuição & Setup:** Instruções de bancada, ganchos Git e quality gates em [CONTRIBUTING.md](CONTRIBUTING.md).

---

### 🖥️ Sistemas Operacionais Suportados

![Linux](https://img.shields.io/badge/Linux-Supported-blue?logo=linux&logoColor=white)
![FreeBSD](https://img.shields.io/badge/FreeBSD-Supported-red?logo=freebsd&logoColor=white)
![OpenBSD](https://img.shields.io/badge/OpenBSD-Supported-yellow?logo=openbsd&logoColor=white)
![NetBSD](https://img.shields.io/badge/NetBSD-Supported-orange?logo=netbsd&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-Supported-black?logo=apple&logoColor=white)
![Windows](<https://img.shields.io/badge/Windows_(Native_/_MSYS2)-Supported-purple?logo=gitforwindows&logoColor=white>)
[![Roadmap](https://img.shields.io/badge/🗺️_Roadmap-TODO.md-teal)](TODO.md)
[![Contributing](https://img.shields.io/badge/🤝_Contributing-CONTRIBUTING.md-orange)](CONTRIBUTING.md)

### 🎨 Interfaces Gráficas & Tecnologias Host

![GNOME](https://img.shields.io/badge/GNOME-Wayland-blue?logo=gnome&logoColor=white)
![KDE Plasma](https://img.shields.io/badge/KDE_Plasma-Wayland-green?logo=kde&logoColor=white)
![Wayland](https://img.shields.io/badge/Wayland-Native-blueviolet?logo=wayland&logoColor=white)
![Podman](https://img.shields.io/badge/Podman-OCI_Containers-purple?logo=podman&logoColor=white)

```mermaid
flowchart TD
    subgraph SO ["🖥️ Sistemas Hospedeiros (Host)"]
        LNX["🐧 Linux (Debian / Arch / Red Hat + Alpine / openSUSE / Void)"]
        BSD["😈 BSDs (FreeBSD / OpenBSD / NetBSD)"]
        MAC["🍎 macOS (Homebrew)"]
        WIN["🪟 Windows (Native / MSYS2 / WSL2)"]
    end

    subgraph PROV ["📦 Camadas de Provisionamento (setup.sh)"]
        BASE["🧱 base (Clean Host Portátil)"]
        DESK["🖥️ desktop (KDE / GNOME Wayland)"]
        VIRT["📦 virtualization (Incus / Podman / Bhyve / Jails)"]
        OPT["🛠️ dev-host & hosts/ (Opt-In)"]
    end

    subgraph PROD ["🎯 Quarteto de Produtividade"]
        SH["🐚 Shell"]
        VT["🔐 Vault"]
        PR["🎨 Profile"]
    end

    SO --> PROV
    PROV --> PROD
```

---

## 🧠 Filosofia: Clone Soberano, Clean Host e Separação `hosts/`

O **Setup** provê a fundação do sistema operacional com privilégios administrativos (`root` / `doas` / `sudo` / Admin):

1. **Clone Soberano (`bootstrap.sh`):** Em 1 linha (`curl -fsSL ... | sh`), o bootstrap clona ou atualiza o repositório em `~/.local/share/setup` (`$SETUP_DIR`), aplica permissões canônicas (`0755`) e dispara o orquestrador local [`setup.sh`](setup.sh) com todos os módulos `core/` disponíveis offline.
2. **Clean Host:** O sistema nativo permanece enxuto e portátil, provendo base de sistema, drivers, interface gráfica e camada de virtualização/containers (`Incus`, `Podman`, `Jails`, `Bhyve`). Ferramentas de desenvolvimento pesadas no host são opt-in via `--profile=dev-host`.
3. **Isolamento de Hardware (`hosts/`):** Quirks físicos específicos de máquinas pessoais (ex: `hosts/vostro3520-freebsd.sh`) vivem segregados em [`hosts/`](hosts/README.md) sob execução opt-in (`--profile=host`), mantendo `freebsd/` e `linux/` 100% portáteis.
4. **Idempotência Rigorosa:** Toda receita pode ser executada múltiplas vezes produzindo o mesmo estado estável.

---

## ⚡ Filosofia Out-of-the-Box (Zero-Friction)

Todo componente deste ecossistema (`Shell`, `Setup`, `Profile`, `Vault`, `Template` e a suíte de editores) nasce para funcionar **out-of-the-box**, sem micro-configurações manuais:

- **Provisionamento completo em um comando:** `lx`, `fb`, `ob`, `nb`, `ix` (VMs) e `fbc`, `lxc`, `ixc` (containers) auto-instalam dependências de host ausentes, baixam imagens oficiais verificadas, aplicam o perfil escolhido (`--env`, `--server`, `--dev`, `--icpc`, `--contest`, `--distro debian|rocky|devuan|alpine`), garantem paridade `sudo` + `doas` sem senha em VMs Linux/BSD (com `pfexec` no OmniOS; desabilitada em `--server`) e transferem/destravam `vault.key` automaticamente quando `--vault` é solicitado.
- **Compatibilidade Linux pronta para daemons:** no FreeBSD (Linuxulator) e no OmniOS (LX-branded Zones), `lxc` provisiona **Devuan + OpenRC** com bloqueio preventivo contra `systemd`, garantindo que bancos de dados e serviços (`postgresql`, `mariadb`, `mongodb`, `nginx`) subam redondos de primeira via `rc-service`.
- **Runtime base unificado (`Python 3.11+` stdlib):** [`common/cli/python-runtime.sh`](common/cli/python-runtime.sh) instala dinamicamente o `Python 3` padrão/mais recente (piso mínimo `3.11+`, ignorando `/usr/bin/python3` antigo no macOS em favor do Homebrew e falhando de forma explícita se abaixo do piso) nos perfis `base`, `shells` e `server` (mantido também em `virtualization` como rede de segurança), sustentando os núcleos sem dependências externas (`common/vm/_vm/`, `Shell/library/virtualization/_hyp/` e `Shell/library/functions/_archive/`) sem gerar bytecode e com **aprimoramento progressivo por detecção de capacidades em tempo de execução (estilo `IFUNC`)** via `_compat.py` (_opt-in_ de `Template/.scripts/_compat.py`, incluindo `PYTHON_LAZY_IMPORTS=all`); no FreeBSD, o interpretador nativo **`flua`** (`/usr/libexec/flua`, embutido no _base system_ sem ports externos) complementa esse núcleo em automação de kernel, ZFS ARC (`zfs-arc.lua`), terminais (`ttys.lua`, `vt-autofont.lua`), login (`ly.lua`), failover/watchdog e Wifibox (`net-auto-switch.lua`, `wifibox.lua`), Jails/Bastille (`jails.lua`, `bastille-inspect.lua`) e hipervisor Bhyve/PF (`bhyve.lua`), enquanto utilitários multi-OS como o resolvedor de ISOs (`common/iso/_iso/`) rodam em `Python 3.11+` stdlib.

## 📂 Estrutura do Projeto

- **[`bootstrap.sh`](bootstrap.sh)** — **Bootstrap Soberano:** Clona/atualiza o repositório em `~/.local/share/setup` e executa `setup.sh`.
- **[`setup.sh`](setup.sh)** — **Orquestrador em Camadas:** Executa perfis (`base`, `shells`, `desktop`, `virtualization`, `dev-host`, `icpc`, `contest`, `host`, `server`), além de `doctor`, `audit` e `test`.
- **[`core/`](core/README.md)** — **Biblioteca de Fundação:** Detecção de plataforma (`detect.sh`), elevação (`elevate.sh`), pacotes (`pkg.sh`), permissões (`perms.sh`) e interface TUI (`ui.sh`).
- **[`hosts/`](hosts/README.md)** — **Perfis de Hardware Opt-In:** Quirks específicos por máquina física (`vostro3520-freebsd.sh`).
- **[`common/`](common/README.md)** — **Receitas Multiplataforma:** CLI (incluindo runtime base `python-runtime.sh`), VMs ([`vm/`](common/vm/README.md)), editores, fontes, gráficos/shaders, Python, Java, Ruby, Git/Got (`got.sh`), linters, escritório, ISOs e segurança.
- **[`freebsd/`](freebsd/README.md)** — **FreeBSD Nativo:** Tunables de kernel (`common/`), Jails/Bastille/Bhyve/Podman (`container/`), KDE Plasma 6 (`desktop/`) e guest KVM (`server/`).
- **[`openbsd/`](openbsd/README.md)** — **OpenBSD Nativo:** `doas.conf`, `sysctl.conf`, `xenodm`, `pkg_add` (`git`, `got`, CLI, editores) e baseline de servidor.
- **[`netbsd/`](netbsd/README.md)** — **NetBSD Nativo:** Bootstrap `pkgin` (`pkgsrc`), `doas`/`sudo`, `sysctl`, pacotes desktop (`got`, CLI, editores) e baseline de servidor.
- **[`macos/`](macos/README.md)** — **macOS (Darwin):** Bootstrap Xcode CLT + Homebrew (`bootstrap-brew.sh`) e bundle desktop (`all.sh`).
- **[`linux/`](linux/README.md)** — **Distribuições Linux:** Workstations famílias Red Hat (Fedora/RHEL/Rocky/Alma), Arch (Arch/CachyOS/Manjaro) e Debian (Debian/Devuan/Ubuntu/Mint), base multi-distro (`common/`), containers (`container/`), WSL2 (`wsl/`) e servidor (`server/`).
- **[`windows/`](windows/README.md)** — **Windows & MSYS2:** Winget declarativo (`winget.json`), Scoop, registro/Hyper-V (`native/`) e receitas UCRT64 (`msys2/`).
- **[`.scripts/`](.scripts/README.md)** — Utilitários de compilação local (`build/`), diagnóstico (`doctor.sh`) e auditoria estática (`audit/`).
- **[`docs/`](docs/README.md)** — Documentação técnica e arquitetural (`ARCHITECTURE.md`, `BOOTSTRAP.md`, `BSD.md`, `LINUX.md`, `MACOS.md`, `WINDOWS.md`, `VAULT.md`).

---

## 🚀 Download, Clone & Bootstrap

### 🗺️ Matriz de Caminhos Canônicos

| Localização Canônica         | Escopo / Privilégios           | Status & Recomendação  | Casos de Uso & Contexto                                             |
| :--------------------------- | :----------------------------- | :--------------------: | :------------------------------------------------------------------ |
| **`~/.local/share/setup`**   | XDG Data (Rootless)            |   ⭐ **Recomendado**   | Padrão soberano (`$SETUP_DIR`) em Linux, BSDs, macOS e MSYS2.       |
| **`~/.config/setup`**        | XDG Config (Rootless)          | 🔵 **Alternativa XDG** | Estações que concentram ferramentas administrativas em `~/.config`. |
| **`~/.setup`**               | Home Direta (Clássico UNIX)    | ⚪ **Fallback Legado** | Sistemas mínimos sem variáveis XDG definidas.                       |
| **`/usr/local/share/setup`** | Global / FHS (`root` / `sudo`) | 🟢 **Sistema Global**  | Workstations administradas multiusuário compartilhadas com `root`.  |

### 📦 Instalação Rápida

Via bootstrap automatizado de 1 linha (instala `git` se necessário, clona em `~/.local/share/setup` e dispara `setup.sh`):

```sh
curl -fsSL https://raw.githubusercontent.com/GabrielFrigo4/setup/main/bootstrap.sh | sh -s -- --profile=base
```

Via clone explícito com **`gh` (preferencial)** ou **Git HTTPS/SSH (fallback)**:

```sh
gh repo clone GabrielFrigo4/setup "${XDG_DATA_HOME:-${HOME}/.local/share}/setup" || \
	git clone "https://github.com/GabrielFrigo4/setup.git" "${XDG_DATA_HOME:-${HOME}/.local/share}/setup"
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=base
```

Execução direta a partir do clone local (`~/.local/share/setup` ou pelo comando `setup` / `upstp` integrado ao **Universal Shell**):

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=base
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=desktop
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=virtualization
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=dev-host
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=host
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" doctor
```

> 💡 **Integração com o Shell (`upstp` & `setup`):** Quando o **Universal Shell** está ativo, `upstp` (`update-setup`) apenas atualiza o clone local via `git pull` sem executar receitas pesadas, enquanto `setup <perfil>` (ex: `setup doctor`, `setup base --dry-run`) aciona o orquestrador de qualquer diretório.

---

## 🚀 Setup do Projeto & Ganchos Git

Para configurar a bancada de desenvolvimento local, ativar os quality gates e validar a integridade do repositório:

```sh
make hooks
make test
make audit
make ci
```

> 🤝 **Instruções Detalhadas:** Consulte o [CONTRIBUTING.md](CONTRIBUTING.md) para convenções de commits, invariantes de engenharia, regras de idempotência e diretrizes de desenvolvimento.

---

## 🔗 Integração com o Quarteto de Produtividade

Após provisionar a máquina hospedeira com o **Setup**:

1. Instale o motor interativo de terminal com o **[Shell](https://github.com/GabrielFrigo4/shell)**.
2. Clone seu cofre de credenciais e chaves criptográficas em `~/.local/share/vault` com o **[Vault](https://github.com/GabrielFrigo4/vault)**.
3. Clone e sincronize seus dotfiles e skills de IA com o **[Profile](https://github.com/GabrielFrigo4/profile)**.

---

## 🌐 Plataformas Suportadas (Out-of-the-Box)

- **7 SOs Cidadãos de Primeira Classe:** `Linux`, `FreeBSD`, `Windows`, `macOS`, `OpenBSD`, `NetBSD` e `illumos` — projetado para operar _out-of-the-box_ imediatamente após `git clone`.
