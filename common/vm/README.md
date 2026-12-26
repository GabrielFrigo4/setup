# 🖥️ Provisionamento Zero-Touch de VMs (`common/vm/`)

> Orquestrador unificado sobre núcleo Python 3 stdlib (`_vm/`) e wrappers POSIX `sh` finos para download verificado de imagens oficiais, geração de `cidata.iso` (NoCloud), `autoinstall(8)` oficial do OpenBSD via PXE/HTTP (zero PTY), provisionamento NetBSD e bootstrap automático do Universal Environment em VMs multi-SO.

---

## 📂 Catálogo de Módulos

| Arquivo                                                | Descrição                                                                                   | Plataforma               |
| :----------------------------------------------------- | :------------------------------------------------------------------------------------------ | :----------------------- |
| [`_compat.py`](_compat.py)                             | Camada _opt-in_ (`# template:sync`) de capacidades Python `3.11+` (estilo `IFUNC`)          | Universal                |
| [`_ui.py`](_ui.py)                                     | Camada _opt-in_ (`# template:sync`) de UI semântica em 3 níveis e `os_icon()`               | Universal                |
| [`_vm/`](_vm/)                                         | Núcleo Python `3.11+` stdlib (CLI, defaults, estado, perfis, imagens e cidata)              | Universal                |
| [`vm-create.sh`](vm-create.sh)                         | Wrapper POSIX fino (`lx`, `fb`, `ob`, `nb`, `ix`, `wn`, `mx`, `ad`) e guarda BM             | Universal (7 SOs)        |
| [`images.sh`](images.sh)                               | Wrapper POSIX fino do resolver/verificador fail-closed de imagens oficiais                  | Universal                |
| [`common.sh`](common.sh)                               | Guarda bare-metal, bootstrap do `python3` e helpers de `virsh`/SSH                          | Universal                |
| [`state.sh`](state.sh)                                 | Wrapper POSIX fino para estado atômico `.env` e alocação de IP                              | Universal                |
| [`profile.sh`](profile.sh)                             | Wrapper POSIX fino de presets, `--with` e prompt de provisionamento                         | Universal                |
| [`cidata.sh`](cidata.sh)                               | Wrapper POSIX fino de `cidata.iso` e injeção UFS offline para NetBSD                        | Universal                |
| [`windows-unattend.sh`](windows-unattend.sh)           | Wrapper POSIX fino de ISO Windows/VirtIO e provisionamento Bhyve                            | Universal                |
| [`openbsd-autoinstall.sh`](openbsd-autoinstall.sh)     | Motor PXE/TFTP + HTTP efêmero oficial do `autoinstall(8)` do OpenBSD (zero PTY)             | Universal                |
| [`netbsd-provision.py`](netbsd-provision.py)           | Provisionador serial orientado a eventos para NetBSD (zero sleep)                           | FreeBSD / Linux          |
| [`bootstrap.sh`](bootstrap.sh)                         | Bootstrap pós-SSH (`virtiofs`/`9p` no KVM, NFSv3 no Bhyve ou clone soberano)                | Universal                |
| [`bootstrap-desktop.sh`](bootstrap-desktop.sh)         | Camada opcional de desktop pós-bootstrap para guests Linux/BSD                              | Universal                |
| [`bootstrap-elev.sh`](bootstrap-elev.sh)               | Helpers de elevação temporária (`--server`) e paridade `sudo`/`doas` em `lx`/`fb`/`ob`/`nb` | Universal                |
| [`backend-bhyve.sh`](backend-bhyve.sh)                 | Ciclo de vida antifrágil, NFSv3 idempotente (`--share`) e snapshots ZFS via `vm-bhyve`      | FreeBSD                  |
| [`backend-kvm.sh`](backend-kvm.sh)                     | Ciclo de vida via `virt-install`/`virsh` com `virtiofs` automático (fallback `9p`)          | Linux                    |
| [`backend-qemu.sh`](backend-qemu.sh)                   | Orquestrador QEMU leve com `-accel whpx`/`hvf`/`nvmm`/`kvm`, TFTP nativo e port-forward SSH | Windows / macOS / NetBSD |
| [`backend-macos-vz.sh`](backend-macos-vz.sh)           | Provisionador nativo de guests `mx` via Virtualization.framework                            | macOS                    |
| [`backend-vmm.sh`](backend-vmm.sh)                     | Provisionador nativo sobre `vmm(4)` e `vmctl` (boot direto de `bsd.rd`)                     | OpenBSD                  |
| [`backend-illumos-bhyve.sh`](backend-illumos-bhyve.sh) | Provisionador nativo bhyve via `zadm`/`zoneadm` sobre ZFS                                   | OmniOS / illumos         |
| [`backend-android.sh`](backend-android.sh)             | Provisionador Android (`waydroid`, `emulator` ou `x86`)                                     | Linux / Universal        |
| [`test_vm.py`](test_vm.py)                             | Suíte `unittest` offline do núcleo `_vm` e integração dos wrappers                          | Universal                |

---

## 🚀 Execução

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" lx
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" lx --distro alpine --shell
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" fb --fs zfs --ram 2G --cpus 2
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" ob --ram 2G
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/images.sh" --dry-run ob --version <X.Y> --format raw
```

### Arquitetura Híbrida (`_vm/` + Wrappers POSIX) e Upstream Oficial

A lógica de parsing, defaults, alocação atômica de estado/IP, perfis de provisionamento, resolução de versões, checksums `SHA256`/`SHA512` e templates NoCloud/Unattend vive em `_vm/` usando apenas a biblioteca padrão do Python `3.11+` (piso mínimo de compatibilidade, sem dependências externas, sem geração de bytecode via `PYTHONDONTWRITEBYTECODE=1 python3 -B`, UTF-8 forçado e `PYTHON_LAZY_IMPORTS=all`), apoiada por `_compat.py` (**aprimoramento progressivo por detecção de capacidades em tempo de execução, estilo `IFUNC`**, sincronizada em modo _opt-in_ de `Template/.scripts/_compat.py`) e por `_ui.py` (emissão semântica em 3 níveis e `os_icon()`, sincronizada de `Template/.scripts/_ui.py`). Os scripts `.sh` principais atuam como wrappers POSIX `sh` finos e 100% retrocompatíveis; caso `python3 >= 3.11` não esteja presente (incluindo o `/usr/bin/python3` antigo do macOS), `common.sh` aciona `common/cli/python-runtime.sh` com saída redirecionada para `stderr`.

Todos os guests baixam dinamicamente a última release oficial direto dos mirrors upstream (Debian stable, Rocky Linux, Alpine Linux cloud, FreeBSD RELEASE, OpenBSD, NetBSD e OmniOS stable), operando em modo estritamente fail-closed sem fallbacks de versão hardcodados e com verificação criptográfica `SHA256`/`SHA512`:

- **`lx` (Debian / Rocky Linux / Alpine Linux / Arch Linux / Artix Linux), `fb` (FreeBSD) e `ix` (OmniOS):** provisionamento zero-touch via `cidata.iso` (`NoCloud` em `ahci-cd`). No `lx`, `root` também recebe a chave SSH pública com `PermitRootLogin prohibit-password` (paridade com BSD/illumos para `--root`). No `lx --distro rocky`, hosts `x86_64` sem suporte `x86-64-v3` recebem aviso em `stderr`. No `lx --distro alpine`, a imagem oficial mais recente (`qcow2` ou `vhd` no Windows sem `qemu-img`, `x86_64`/`aarch64`, verificação `SHA512`) é resolvida dinamicamente em `dl-cdn.alpinelinux.org/alpine/latest-stable/releases/cloud/` (fallback `cdn.alpinelinux.org`, suportando `--version <X.Y>` ou `<X.Y.Z>`), com boot `limine` híbrido sem Secure Boot no KVM, usuário inicial em `/bin/sh` (`wheel`) e serviços via OpenRC/`apk`. No `lx --distro arch`, a imagem cloud oficial (`Arch-Linux-x86_64-cloudimg.qcow2`, `SHA256`) é resolvida em `geo.mirror.pkgbuild.com/images/latest/` (`pacman` + `systemd`). No `lx --distro artix`, a ISO base OpenRC oficial (`artix-base-openrc-YYYYMMDD-x86_64.iso`, `SHA256`) é resolvida em `iso.artixlinux.org/iso/` / `mirrors.dotsrc.org/artix-linux/iso/` (`pacman` + OpenRC, sem `systemd`).
- **Trade-off `musl`/BusyBox vs `glibc` (Alpine):** o Alpine entrega imagem mínima e boot rápido, sendo indicado para `--none`, `--shell` e `--env`. Para `--dev` (`setup.sh dev-host`, que instala toolchains completos, editores, Java, shaders, Ollama e linters) ou cargas dependentes de binários e _wheels_ pré-compilados em `glibc`, prefira Debian (padrão) ou Rocky Linux.
- **`ob` (OpenBSD):** download oficial de `bsd.rd` + `BOOTX64.EFI`/`BOOTAA64.EFI` em `cdn.openbsd.org` (verificados por `SHA256`), servidos via PXE/TFTP (`auto_install` + `etc/boot.conf` com `com0 115200`) e HTTP efêmero (`install.conf` declarativo oficial do `autoinstall(8)`), sem nenhum PTY ou disputa de `boot>`. Após o reboot automático no disco `sd0`, `/etc/doas.conf` e `sshd_config` são aplicados via SSH.
- **`nb` (NetBSD):** no FreeBSD Bhyve, a via primária é injeção offline direta na partição UFS da imagem oficial `live.img` via `mdconfig` (`/boot.cfg` com `com0`, `/etc/rc.conf`, `sshd=YES`, IP estático, `authorized_keys` e hook one-shot de 1º boot), com fallback automático para `netbsd-provision.py` (console serial orientado a eventos, zero sleep). No Linux KVM, o provisionamento usa diretamente `netbsd-provision.py`.

### Política Zero-Vestígio, Antifrágil & Compartilhamento

- Tentativas interrompidas de `create` acionam rollback automático e limpam diretórios/datasets órfãos sem `.conf`, tanto no próximo `create` quanto via `destroy`.
- Imagens-base baixadas e ISOs `cidata.iso` são ejetadas e removidas automaticamente após a criação (preserve a imagem-base opcionalmente com `--keep-image`).
- Verificação criptográfica de checksum (`SHA256`/`SHA512`) opera em modo **fail-closed** por padrão (desabilitável explicitamente via `--no-verify`).
- Compartilhamento host-guest usa **`virtiofs`** automaticamente para guests Linux em Linux KVM (com fallback transparente para `9p`) e **NFSv3** idempotente no FreeBSD Bhyve (`--share <dir>`).
- O comando `destroy` remove disco/dataset ZFS, registros temporários e entradas correspondentes em `~/.ssh/known_hosts`.
- **Elevação nativa & paridade `sudo` + `doas`:** VMs padrão instalam e configuram **ambos** `sudo` e `doas` sem senha onde disponíveis (`lx` via `apt`/`dnf`/`apk`/`pacman`/`zypper`/`xbps-install`, `fb` via `security/doas` + `security/sudo`, `nb` via `pkg_add doas sudo` e `ob` mantendo `doas` nativo + `sudo` via `pkg_add -I` quando disponível), inclusive em `--none` (via `bootstrap.sh --elevation-only` quando o IP responde); o OmniOS (`ix`) mantém `pfexec` (`Primary Administrator`). Com `--server` (ou `VM_SERVER=1`), `NOPASSWD`, `permit nopass` e `Primary Administrator` são desativados em favor de `permit persist` e `ALL=(ALL:ALL) ALL`; o bootstrap concede elevação temporária via `root` e a revoga automaticamente ao concluir ou falhar.
- **Múltiplas instâncias (`-n`/`--name`):** cada VM adicional recebe um IP livre automaticamente no pool `192.168.8.10`..`250` e registra seus metadados (`VM_NAME`, `VM_GUEST_ID`, `VM_USER`, `VM_IP`, `VM_SSH_PORT`, `VM_DISTRO`) em `${XDG_STATE_HOME:-$HOME/.local/state}/shell/vms/<nome>.env`.
