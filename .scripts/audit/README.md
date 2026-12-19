<!-- template:sync -->

# Suíte Canônica de Auditoria Estática

> Catálogo e uso dos módulos de auditoria estática do ecossistema em `.scripts/audit/`.

## Módulos de Auditoria

| Módulo             | Escopo e Verificação                                                                         | Referência de Domínio   |
| :----------------- | :------------------------------------------------------------------------------------------- | :---------------------- |
| **`all.py`**       | Orquestrador central da suíte completa de auditoria                                          | Quality Gate Integrado  |
| **`banners.py`**   | Geometria de banners (64 hífens) e réguas de seções (32 colunas)                             | Regra do Não-Vazamento  |
| **`comments.py`**  | Taxonomia tripartite de comentários em scripts e blocos Markdown                             | Clean Code              |
| **`formats.py`**   | Validação sintática de arquivos declarativos (JSON, YAML, PS1, REG)                          | Integridade de Formatos |
| **`links.py`**     | Consistência de links relativos entre documentos Markdown                                    | Hiperlinks Canônicos    |
| **`monoliths.py`** | Teto de tamanho de scripts (`<= 256` linhas, sweet spot `<= 128`)                            | Orçamento de Linhas     |
| **`nanos.py`**     | Detecção de micro-scripts fragmentados (`>= 8` linhas)                                       | Consolidação Temática   |
| **`skills.py`**    | Frontmatter YAML real, `16–128` linhas, `<= 8 KB`, `references/`, `rules/*.md` e `AGENTS.md` | Arquitetura de Skills   |
| **`syntax.py`**    | Portabilidade POSIX `sh`, shebangs, `set -eu` e modos de arquivo                             | Portabilidade UNIX      |
| **`tone.py`**      | Densidade de sinal, tom técnico sóbrio e ausência de escapes octais em ANSI                  | Tom Técnico Estilo RFC  |

## Execução Operacional

Execute a suíte completa via `Makefile` ou diretamente com Python 3 sem gerar bytecode:

```sh
make audit
PYTHONDONTWRITEBYTECODE=1 python3 -B .scripts/audit/all.py
PYTHONDONTWRITEBYTECODE=1 python3 -B .scripts/audit/all.py --root ../OutroRepo
```

Todos os módulos aceitam `--root <dir>` para auditar qualquer repositório externo sem duplicar `.scripts/audit/`. Para auditar skills, rules e `AGENTS.md` (avisos são fatais por padrão; `--warn-only` permite diagnóstico local não bloqueante e `--strict` permanece por compatibilidade):

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -B .scripts/audit/skills.py --root .
PYTHONDONTWRITEBYTECODE=1 python3 -B .scripts/audit/skills.py --root ../Shell --warn-only
```
