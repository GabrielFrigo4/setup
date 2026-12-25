# 🩹 Windows Hotfixes — Contrato de Contenção Temporária

> Patches cirúrgicos e temporários de SO com rastreabilidade upstream, rollback nativo e Sunset obrigatório.

---

## 📜 Contrato Obrigatório (`hotfix/`)

Todo artefato nesta pasta obedece às regras abaixo e permanece isolado em `Setup` (não vazar workarounds específicos de SO para `Shell`):

1. **Rastreabilidade Upstream:** Referência explícita a PR, issue, KB ou commit upstream.
2. **Guarda Future-Safe:** Verificação dinâmica de build/versão do Windows que converte a receita em no-op automático após o lançamento corrigido.
3. **Rollback Nativo:** Reversão segura via ponto de restauração (`VSS`) ou backup de registro/configuração.
4. **Sunset Explícito:** Registro obrigatório em [`TODO.md`](../../TODO.md) indicando o marco de remoção definitiva.

---

## 📂 Hotfixes Ativos

Nenhum hotfix ativo no momento.
