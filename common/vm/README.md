# 🖥️ Provisionamento Zero-Touch de VMs (`common/vm/`)

> Orquestrador unificado para download verificado de imagens oficiais, geração de `cidata.iso` (NoCloud), provisionamento serial desassistido e bootstrap automático do Universal Environment em VMs multi-SO.

---

## 📂 Catálogo de Módulos

| Arquivo                                      | Descrição                                                                                       | Plataforma           |
| :------------------------------------------- | :---------------------------------------------------------------------------------------------- | :------------------- |
| [`vm-create.sh`](vm-create.sh)               | Ponto de entrada único (`lx`, `fb`, `ob`, `nb`, `il`) com `--version`, `--fs` e guarda BM       | Universal (6 SOs)    |
| [`images.sh`](images.sh)                     | Downloader e verificador fail-closed (Debian, FreeBSD UFS/ZFS, OpenBSD, NetBSD, OmniOS)         | Universal            |
| [`common.sh`](common.sh)                     | Guarda bare-metal, descoberta de chave SSH e gerador de ISO NoCloud `cidata`                    | Universal            |
| [`serial-provision.py`](serial-provision.py) | Driver enxuto para `autoinstall(8)` oficial do OpenBSD (`/auto_install.conf`) e fallback NetBSD | Universal (Python 3) |
| [`bootstrap.sh`](bootstrap.sh)               | Bootstrap pós-SSH (`virtiofs`/`9p` no KVM, NFSv3 no Bhyve ou clone soberano)                    | Universal            |
| [`backend-bhyve.sh`](backend-bhyve.sh)       | Ciclo de vida, NFSv3 idempotente (`--share`) e snapshots ZFS via `vm-bhyve`                     | FreeBSD              |
| [`backend-kvm.sh`](backend-kvm.sh)           | Ciclo de vida via `virt-install`/`virsh` com `virtiofs` automático (fallback `9p`)              | Linux                |
| [`backend-qemu.sh`](backend-qemu.sh)         | Orquestrador QEMU leve com `-accel hvf` / `-accel nvmm` e port-forward SSH                      | macOS / NetBSD       |
| [`backend-vmm.sh`](backend-vmm.sh)           | Provisionador nativo sobre `vmm(4)` e `vmctl`                                                   | OpenBSD              |
| [`backend-hyperv.ps1`](backend-hyperv.ps1)   | Provisionador nativo Hyper-V (Gen2 para `lx`/`fb`, Gen1 para `ob`/`nb`)                         | Windows              |

---

## 🚀 Execução

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" lx
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" fb --fs zfs --ram 2G --cpus 2
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" il --ram 4G
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/images.sh" --dry-run ob --version <X.Y> --format raw
```

### Arquitetura 100% Oficial Upstream (Zero Imagens Comunitárias Defasadas)

Todos os 5 guests baixam dinamicamente a última release oficial direto dos mirrors upstream (sempre atualizados no dia do lançamento: Debian stable, Rocky Linux, FreeBSD RELEASE, OpenBSD, NetBSD e OmniOS stable), operando em modo estritamente fail-closed sem fallbacks de versão hardcodados e com verificação criptográfica `SHA256`/`SHA512`:

- **`lx` (Debian / Rocky Linux), `fb` (FreeBSD) e `il` (OmniOS):** provisionamento zero-touch via `cidata.iso` (`NoCloud` em `ahci-cd`).
- **`nb` (NetBSD):** injeção offline direta na partição UFS da imagem oficial `live.img` via `mdconfig` no FreeBSD Bhyve (`/boot.cfg` com `com0`, `/etc/rc.conf`, `sshd=YES`, IP estático, `authorized_keys` e hook one-shot de 1º boot), sem PTY.
- **`ob` (OpenBSD):** instalação declarativa oficial via `autoinstall(8)` (`/auto_install.conf` na RAM disk do `bsd.rd` com console `com0`, chave SSH pública e particionamento GPT automático), seguida de configuração pós-boot de `/etc/doas.conf` via SSH.

### Política Zero-Vestígio & Compartilhamento

- Imagens-base baixadas e ISOs `cidata.iso` são ejetadas e removidas automaticamente após a criação (preserve a imagem-base opcionalmente com `--keep-image`).
- Verificação criptográfica de checksum (`SHA256`/`SHA512`) opera em modo **fail-closed** por padrão (desabilitável explicitamente via `--no-verify`).
- Compartilhamento host-guest usa **`virtiofs`** automaticamente para guests Linux em Linux KVM (com fallback transparente para `9p`) e **NFSv3** idempotente no FreeBSD Bhyve (`--share <dir>`).
- O comando `destroy` remove disco/dataset ZFS, registros temporários e entradas correspondentes em `~/.ssh/known_hosts`.

- **Múltiplas instâncias (`-n`/`--name`):** cada VM adicional recebe um IP livre automaticamente no pool `192.168.8.10`..`250` e registra seus metadados (`VM_NAME`, `VM_GUEST_ID`, `VM_USER`, `VM_IP`, `VM_SSH_PORT`) em `${XDG_STATE_HOME:-$HOME/.local/state}/shell/vms/<nome>.env`.
