# 🩹 FreeBSD Hotfixes — Contrato de Contenção Temporária

> Patches cirúrgicos e temporários de kernel/SO com rastreabilidade upstream, rollback nativo e Sunset obrigatório.

---

## 📜 Contrato Obrigatório (`hotfix/`)

Todo artefato nesta pasta obedece integralmente às quatro regras abaixo e permanece isolado em `Setup` (não vazar workarounds específicos de SO para `Shell`):

1. **Rastreabilidade Upstream:** Referência explícita a PR, commit ou revisão Phabricator upstream (ex.: FreeBSD PR `300076` / commit `2bdde7628113` / Phabricator `D63187`).
2. **Guarda Future-Safe:** Verificação de versão do kernel (`1500000 <= uname -K < 1503000`) que converte a receita em no-op automático fora do host afetado, dentro de Jails ou após o lançamento corrigido.
3. **Rollback Nativo:** Criação preventiva de Boot Environment ZFS via `bectl`, instalação out-of-tree em `/boot/modules/` (sem sobrescrever `/boot/kernel/`) e compilação KBI-safe via `build(7)` (`config(8)` + `KERNBUILDDIR`).
4. **Sunset Explícito:** Registro obrigatório em [`TODO.md`](../../../TODO.md) indicando o marco de remoção definitiva (`FreeBSD 15.3-RELEASE` ou `16.0-RELEASE`).

---

## 📂 Hotfixes Ativos

| Arquivo                                        | Upstream                                | Guarda (`uname -K`)      | Sunset                          |
| :--------------------------------------------- | :-------------------------------------- | :----------------------- | :------------------------------ |
| [`linux64-epoll-fix.sh`](linux64-epoll-fix.sh) | PR `300076` / `2bdde7628113` / `D63187` | `1500000 <= K < 1503000` | `15.3-RELEASE` / `16.0-RELEASE` |
