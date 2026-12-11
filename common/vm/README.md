# 🖥️ Provisionamento Zero-Touch de VMs (`common/vm/`)

> Orquestrador unificado para download verificado de imagens oficiais, geração de `cidata.iso` (NoCloud), `autoinstall(8)` oficial do OpenBSD via PXE/HTTP (zero PTY), injeção offline UFS para NetBSD e bootstrap automático do Universal Environment em VMs multi-SO.

---

## 📂 Catálogo de Módulos

| Arquivo                                                | Descrição                                                                                 | Plataforma        |
| :----------------------------------------------------- | :---------------------------------------------------------------------------------------- | :---------------- |
| [`vm-create.sh`](vm-create.sh)                         | Ponto de entrada único (`lx`, `fb`, `ob`, `nb`, `il`) com `--version`, `--fs` e guarda BM | Universal (6 SOs) |
| [`images.sh`](images.sh)                               | Downloader e verificador fail-closed (Debian, Rocky, FreeBSD, OpenBSD, NetBSD, OmniOS)    | Universal         |
| [`common.sh`](common.sh)                               | Guarda bare-metal, descoberta de chave SSH e helpers de ciclo de vida                     | Universal         |
| [`cidata.sh`](cidata.sh)                               | Gerador de `cidata.iso` (NoCloud) e injeção UFS offline para NetBSD (zero PTY)            | Universal         |
| [`openbsd-autoinstall.sh`](openbsd-autoinstall.sh)     | Motor PXE/TFTP + HTTP efêmero oficial do `autoinstall(8)` do OpenBSD (zero PTY)           | Universal         |
| [`bootstrap.sh`](bootstrap.sh)                         | Bootstrap pós-SSH (`virtiofs`/`9p` no KVM, NFSv3 no Bhyve ou clone soberano)              | Universal         |
| [`backend-bhyve.sh`](backend-bhyve.sh)                 | Ciclo de vida antifrágil, NFSv3 idempotente (`--share`) e snapshots ZFS via `vm-bhyve`    | FreeBSD           |
| [`backend-kvm.sh`](backend-kvm.sh)                     | Ciclo de vida via `virt-install`/`virsh` com `virtiofs` automático (fallback `9p`)        | Linux             |
| [`backend-qemu.sh`](backend-qemu.sh)                   | Orquestrador QEMU leve com `-accel hvf` / `-accel nvmm`, TFTP nativo e port-forward SSH   | macOS / NetBSD    |
| [`backend-vmm.sh`](backend-vmm.sh)                     | Provisionador nativo sobre `vmm(4)` e `vmctl` (boot direto de `bsd.rd`)                   | OpenBSD           |
| [`backend-illumos-bhyve.sh`](backend-illumos-bhyve.sh) | Provisionador nativo bhyve via `zadm`/`zoneadm` sobre ZFS                                 | OmniOS / illumos  |
| [`backend-hyperv.ps1`](backend-hyperv.ps1)             | Provisionador nativo Hyper-V (Gen2 para `lx`/`fb`, Gen1 para `ob`/`nb`)                   | Windows           |

---

## 🚀 Execução

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" lx
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" fb --fs zfs --ram 2G --cpus 2
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" ob --ram 2G
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/images.sh" --dry-run ob --version <X.Y> --format raw
```

### Arquitetura 100% Oficial Upstream e Zero PTY

Todos os 5 guests baixam dinamicamente a última release oficial direto dos mirrors upstream (sempre atualizados no dia do lançamento: Debian stable, Rocky Linux, FreeBSD RELEASE, OpenBSD, NetBSD e OmniOS stable), operando em modo estritamente fail-closed sem fallbacks de versão hardcodados, sem drivers PTY/seriais e com verificação criptográfica `SHA256`/`SHA512`:

- **`lx` (Debian / Rocky Linux), `fb` (FreeBSD) e `il` (OmniOS):** provisionamento zero-touch via `cidata.iso` (`NoCloud` em `ahci-cd`).
- **`ob` (OpenBSD):** download oficial de `bsd.rd` + `BOOTX64.EFI`/`BOOTAA64.EFI` em `cdn.openbsd.org` (~5 MB verificados por `SHA256`), servidos via PXE/TFTP (`auto_install` + `etc/boot.conf` com `com0 115200`) e HTTP efêmero (`install.conf` declarativo oficial do `autoinstall(8)`), sem nenhum PTY ou disputa de `boot>`. Após o reboot automático no disco `sd0`, `/etc/doas.conf` e `sshd_config` são aplicados via SSH.
- **`nb` (NetBSD):** injeção offline direta na partição UFS da imagem oficial `live.img` via `mdconfig` no FreeBSD Bhyve (`/boot.cfg` com `com0`, `/etc/rc.conf`, `sshd=YES`, IP estático, `authorized_keys` e hook one-shot de 1º boot), sem PTY.

### Política Zero-Vestígio, Antifrágil & Compartilhamento

- Tentativas interrompidas de `create` acionam rollback automático (`trap EXIT`) e limpam diretórios/datasets órfãos sem `.conf`, tanto no próximo `create` quanto via `destroy`.
- Imagens-base baixadas e ISOs `cidata.iso` são ejetadas e removidas automaticamente após a criação (preserve a imagem-base opcionalmente com `--keep-image`).
- Verificação criptográfica de checksum (`SHA256`/`SHA512`) opera em modo **fail-closed** por padrão (desabilitável explicitamente via `--no-verify`).
- Compartilhamento host-guest usa **`virtiofs`** automaticamente para guests Linux em Linux KVM (com fallback transparente para `9p`) e **NFSv3** idempotente no FreeBSD Bhyve (`--share <dir>`).
- O comando `destroy` remove disco/dataset ZFS, registros temporários e entradas correspondentes em `~/.ssh/known_hosts`.
- **Múltiplas instâncias (`-n`/`--name`):** cada VM adicional recebe um IP livre automaticamente no pool `192.168.8.10`..`250` e registra seus metadados (`VM_NAME`, `VM_GUEST_ID`, `VM_USER`, `VM_IP`, `VM_SSH_PORT`) em `${XDG_STATE_HOME:-$HOME/.local/state}/shell/vms/<nome>.env`.
