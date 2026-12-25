# 🗺️ Roadmap & Status — Universal Setup

> **Status:** 🟡 **Em acompanhamento — 1 hotfix temporário com Sunset agendado**

---

## ⏳ Sunset de Hotfixes Temporários

- **`freebsd/common/hotfix/linux64-epoll-fix.sh`** — Workaround temporário out-of-tree (`linux64.ko` em `/boot/modules/`) para o bug de `epoll` em Linuxulator (`DTYPE_INOTIFY` / `DTYPE_TIMERFD` / `DTYPE_KQUEUE`), corrigido upstream em **FreeBSD PR `300076`** / commit **`2bdde7628113`** / Phabricator **`D63187`**.
    - **Critério de remoção (Sunset):** Deletar o arquivo e remover referências quando a base alvo atingir **FreeBSD `15.3-RELEASE`** ou **`16.0-RELEASE`** (`uname -K >= 1503000`).
