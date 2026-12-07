# 🖥️ Provisionamento Zero-Touch de VMs (`common/vm/`)

> Orquestrador unificado para download verificado de imagens oficiais, geração de `cidata.iso` (NoCloud), provisionamento serial desassistido e bootstrap automático do Universal Environment em VMs multi-SO.

---

## 📂 Catálogo de Módulos

| Arquivo                                      | Descrição                                                                       | Plataforma           |
| :------------------------------------------- | :------------------------------------------------------------------------------ | :------------------- |
| [`vm-create.sh`](vm-create.sh)               | Ponto de entrada único (`lx`, `fb`, `ob`, `nb`) com guarda bare-metal           | Universal (6 SOs)    |
| [`images.sh`](images.sh)                     | Downloader e verificador de checksum para Debian, FreeBSD, OpenBSD e NetBSD     | Universal            |
| [`common.sh`](common.sh)                     | Guarda bare-metal, descoberta de chave SSH e gerador de ISO NoCloud `cidata`    | Universal            |
| [`serial-provision.py`](serial-provision.py) | Automação serial via PTY stdlib para instalação desassistida OpenBSD e NetBSD   | Universal (Python 3) |
| [`bootstrap.sh`](bootstrap.sh)               | Bootstrap pós-SSH (NFSv3 no Debian/Bhyve ou clone soberano Setup/Shell/Profile) | Universal            |
| [`backend-bhyve.sh`](backend-bhyve.sh)       | Ciclo de vida e snapshots ZFS via `vm-bhyve`                                    | FreeBSD              |
| [`backend-kvm.sh`](backend-kvm.sh)           | Ciclo de vida via `virt-install` e `virsh`                                      | Linux                |
| [`backend-qemu.sh`](backend-qemu.sh)         | Orquestrador QEMU leve com `-accel hvf` / `-accel nvmm` e port-forward SSH      | macOS / NetBSD       |
| [`backend-vmm.sh`](backend-vmm.sh)           | Provisionador nativo sobre `vmm(4)` e `vmctl`                                   | OpenBSD              |
| [`backend-hyperv.ps1`](backend-hyperv.ps1)   | Provisionador nativo Hyper-V (Gen2 para `lx`/`fb`, Gen1 para `ob`/`nb`)         | Windows              |

---

## 🚀 Execução

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" lx
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/vm-create.sh" fb --ram 2G --cpus 2
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/common/vm/images.sh" --dry-run ob --format raw
```

### Política Zero-Vestígio

- Imagens-base baixadas e ISOs `cidata.iso` são ejetadas e removidas automaticamente após a criação (preserve a imagem-base opcionalmente com `--keep-image`).
- O comando `destroy` remove disco/dataset ZFS, registros temporários e entradas correspondentes em `~/.ssh/known_hosts`.
