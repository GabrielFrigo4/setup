# 🖥️ Hypervisors e Virtualização Completa

Enquanto os [Containers (Podman/Incus/Jails)](CONTAINERS.md) são a primeira linha de frente para isolamento de processos sobre o mesmo kernel, a **virtualização completa de hardware (VMs)** desempenha um papel estratégico insubstituível na nossa estação de trabalho.

---

## 🔄 A Simbiose Cruzada: Linux ⟷ FreeBSD

No nosso ecossistema dual, as VMs não servem para abstração teórica — elas resolvem a ponte prática entre os dois mundos:

1. **No Linux (Fedora ➔ VM FreeBSD):**
    - Quando precisamos rodar ferramentas nativas do ecossistema BSD, testar scripts POSIX estritos ou validar arquiteturas do FreeBSD enquanto estamos no Fedora, subimos uma VM FreeBSD via **KVM** (ou diretamente pelo **Incus** com `incus launch images:freebsd/<versão> ... --vm`).
2. **No FreeBSD (FreeBSD ➔ VM Linux):**
    - O FreeBSD é lendário para Jails e storage ZFS, mas certas ferramentas de automação e orquestração de nuvem moderna (como o **Incus** e testes com **OpenTofu / Terraform**) dependem estritamente do kernel Linux.
    - No FreeBSD, utilizamos o **bhyve** para subir uma VM Linux completa. Dentro dessa VM Linux, rodamos o Incus e o OpenTofu com desempenho nativo e isolamento total, sem forçar ferramentas incompatíveis no host FreeBSD.

---

## 🛡️ O Papel Crítico do ZFS (ZVOLs)

Em vez de usar arquivos de imagem soltos (`.qcow2`, `.vmdk`, `.raw`), todas as nossas máquinas virtuais utilizam **ZVOLs** (volumes de bloco direto providos pelo ZFS):

- **Desempenho de Bloco:** A VM escreve diretamente no volume bruto sem a sobrecarga de intermediários.
- **Snapshots Instantâneos em Nível de Bloco:** Congelamento e reversão de uma VM inteira em milissegundos.
- **Compressão Transparente:** Redução drástica do espaço em disco ocupado pelas imagens de sistema.

---

## 🛠️ Tecnologias por Plataforma (Matriz 6 SOs & Anti-Nesting)

Todas as plataformas bare-metal compartilham os comandos unificados `virt`, `lx` (Linux), `fb` (FreeBSD), `ob` (OpenBSD), `nb` (NetBSD) e `il` (OmniOS/illumos), com suporte de primeira linha a múltiplas instâncias via `-n <nome>` / `--name <nome>`, com provisionamento zero-touch via [`common/vm/vm-create.sh`](../common/vm/vm-create.sh). Por invariante estrita de arquitetura, **VMs, WSL e Containers são bloqueados de gerenciar VMs** (validação `_detect_virt_env` == `bare-metal`).

### 1. 😈 FreeBSD: bhyve

- **O que é:** Hypervisor _Type-2_ nativo construído dentro do kernel do FreeBSD, ultraleve e sem bloatware.
- **Uso Principal:** Provisionar as VMs padrão `lx` (`192.168.8.2`), `fb` (`192.168.8.3`), `ob` (`192.168.8.4`), `nb` (`192.168.8.5`) e `il` (`192.168.8.6`), além de instâncias adicionais (`-n <nome>`) com alocação automática e livre de colisão no pool `192.168.8.10`..`250` (registradas em `~/.local/state/shell/vms/<nome>.env`), além de hospedar o guest Alpine do Wifibox.
- **Gerenciamento de Recursos & Autostart Desativado (`vm_list=""`):** A alocação de memória segue a regra de 8 partes: 1/8 para a VM, 3/8 para o ZFS ARC (6 GB em 16 GB) e 4/8 para o Host.

### 2. 🐧 Linux: KVM / Libvirt

- **O que é:** Virtualização _Type-1_ acelerada por hardware integrada ao kernel Linux.
- **Uso Principal:** Provisionar `lx`, `fb`, `ob`, `nb` e `il` (incluindo múltiplas instâncias com `-n <nome>`) via `virt-install` e `virsh` com `virtiofs` automático, mantendo `lxc` dedicado ao Incus para containers.

### 3. 🪟 Windows: Hyper-V

- **Hyper-V:** Orquestrado via `Setup/common/vm/backend-hyperv.ps1` (Gen2 sem Secure Boot para `lx`/`fb`; Gen1 para `ob`/`nb`), exposto em PowerShell, NuShell, CMD e MSYS2.

### 4. 🍎 macOS (`hvf`) & 🚩 NetBSD (`nvmm`) & 🐡 OpenBSD (`vmm`)

- **macOS & NetBSD:** Gerenciados por [`common/vm/backend-qemu.sh`](../common/vm/backend-qemu.sh) com aceleração nativa `-accel hvf` / `-accel nvmm` e encaminhamento SSH local determinístico (`127.0.0.1:2222-2225`).
- **OpenBSD:** Gerenciado via `vmm(4)` / `vmctl` (`amd64`, console serial `com0`).
