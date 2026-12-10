# 📦 Containers e Isolamento de SO

Conforme ditado pelo documento de [Filosofia](PHILOSOPHY.md), a abordagem primária para ambientes de desenvolvimento no Host é o **isolamento estrito em containers**.

Nosso ecossistema opera sob dois níveis complementares de conteinerização:

1. **Containers Efêmeros / OCI (Podman / Docker):** Para microsserviços, bancos de dados temporários e ferramentas isoladas.
2. **Containers de Sistema (Incus / Bastille Jails):** Para ambientes operacionais completos (com init, persistência e múltiplos serviços simultâneos), comportando-se como máquinas virtuais leves de alta densidade.

---

## ⚡ 1. Containers Efêmeros (Podman First)

No nosso ecossistema, **o Podman é o padrão primário para containers OCI**, substituindo o Docker tradicional:

- **Por que Podman?**
    - **Daemonless:** Não há um processo `dockerd` rodando permanentemente como root em background consumindo recursos do host.
    - **Rootless por Padrão:** Os containers rodam sob o usuário padrão sem exigir privilégios administrativos.
    - **Compatibilidade:** Suporta a especificação OCI (`podman run`, `podman-compose`, `Containerfile` / `Dockerfile`).
    - **Multi-OS:** Alinha-se tanto com o Fedora (onde é cidadão de primeira classe nativo) quanto com o FreeBSD (que possui suporte a Podman).
- **Quando Usar:** Subir um banco de dados PostgreSQL rápido para testes, rodar um Redis ou executar ferramentas pontuais empacotadas do Docker Hub.

---

## 🏛️ 2. Containers de Sistema (Incus & Bastille Jails)

Enquanto o Podman isola processos de aplicação única, os **Containers de Sistema** oferecem um sistema operacional completo rodando nativamente sobre o kernel do host:

### 🐧 Linux: Incus (`lxc` / `container` / `cntr`)

- **Tecnologia Base:** LXC (Namespaces do kernel, Cgroups v2).
- **Gerenciador:** **[Incus](https://linuxcontainers.org/incus/)** (mantido pela comunidade oficial do Linux Containers), orquestrado pelos comandos `lxc` e `container`/`cntr` (permitido em Linux bare-metal e VMs Linux; bloqueado dentro de containers).
- **Experiência:** Provisiona instâncias completas de Debian, Arch Linux, Alpine ou Fedora em menos de 2 segundos (`lxc create`).

### 😈 FreeBSD: Bastille & Jails (`fbc` / `container` / `cntr`)

- **Tecnologia Base:** FreeBSD Jails nativo.
- **Gerenciador:** **[BastilleBSD](https://bastillebsd.org/)**, orquestrado pelos comandos `fbc` e `container`/`cntr` (exclusivo FreeBSD; bloqueado dentro de Jails).
- **Experiência:** Isolamento de processos, redes e interfaces virtuais (VNET) com segurança lendária e consumo irrisório de memória (`fbc create`).

---

## 🛡️ O Papel Crítico do ZFS nos Containers

Tanto no FreeBSD quanto no Linux, os diretórios base dos containers (Incus e Bastille) devem residir diretamente sobre datasets do **ZFS**:

1. **Snapshots Instantâneos:** Capacidade de congelar o estado exato de um container antes de rodar migrações de banco ou compilações arriscadas.
2. **Clonagem Imediata (Copy-on-Write):** Instanciação de réplicas inteiras de containers sem consumo de disco adicional até que os dados sejam modificados.
3. **Resiliência e Checksums:** Proteção em tempo real contra corrupção silenciosa de dados (_bit rot_).

---

> 💡 **Resumo Prático:**
>
> - Precisa de um banco de dados Postgres para um teste rápido? `podman run --rm -d postgres`
> - Precisa de um ambiente de desenvolvimento completo com compiladores e bibliotecas? Suba um container de sistema no **Incus** (Linux) ou no **Bastille** (FreeBSD).
> - **O Host permanece sempre limpo e intocado.**

### Múltiplas Instâncias, Rede Isolada & Compartilhamento Nativo (`fbc`, `lxc`, `ilc`)

- Todos os orquestradores de container (`fbc` Bastille, `lxc` Linuxulator/Incus/LX-zone e `ilc` illumos Zones) suportam múltiplas instâncias via `-n <nome>` / `--name <nome>`.
- Quando `bastille0` (`192.168.10.0/24`) está ativa no host FreeBSD, cada container recebe automaticamente um IP livre em `192.168.10.10`..`250`, permitindo acesso direto do host via `http://192.168.10.X:<porta>` sem colisão de portas.
- No FreeBSD (`lxc`), o bootstrap resolve dinamicamente o release estável do **Devuan** (baseado no Debian estável, sem `systemd`) com **OpenRC** out-of-the-box.
- **Compartilhamento zero-copy (`--share` / `--share-ro`):** passe `--share <dir>` (leitura/escrita) ou `--share-ro <dir>` (somente leitura) para montar uma pasta específica do host dentro do container via `nullfs` (FreeBSD Bastille/Linuxulator), `disk` (Incus) ou `lofs` (illumos Zones), sem expor seu `$HOME` inteiro.

### Por que Devuan + OpenRC nas Linux Jails do FreeBSD?

Embora o **FreeBSD Handbook** exemplifique Linux Jails via `debootstrap` usando **Debian** e **Ubuntu**, na prática ambas as distribuições trazem atrito recorrente com o `systemd` (que não executa sobre o Linuxulator do FreeBSD, gerando falhas em `postinst`, `systemctl` e gerenciamento de serviços).

Os **dois padrões ouro reais** para Linux Jails completas no FreeBSD são:

- **Devuan + OpenRC** _(adotado neste projeto)_: padrão ouro para o ecossistema `glibc` / `.deb`, preservando compatibilidade binária com pacotes Debian estáveis e gerenciamento limpo de daemons via OpenRC (`rc_sys="lxc"`, `rc_provide="loopback net localmount"`, sem `systemd`).
- **Alpine Linux + OpenRC**: padrão ouro para o ecossistema `musl` / minimalista, ideal quando o foco é pegada mínima de disco e não há dependência de binários pré-compilados contra `glibc`.

A escolha entre os dois depende essencialmente do requisito de `libc` (`glibc` vs. `musl`) e do caso de uso. Para manter isolamento e estabilidade sob o Linuxulator, as montagens aplicam `devfs` com ruleset `4` (`devfsrules_jail`), `linprocfs`, `linsysfs`, `fdescfs` com `-o linrdlnk` e `tmpfs` limitado em `/dev/shm` (`mode=1777,size=512m`) e `/run` (`mode=0755,size=64m`).
