.POSIX:
.SILENT:

MAKEFLAGS += --no-print-directory -s

# ----------------------------------------------------------------
# Makefile: Setup Provisioning
# ----------------------------------------------------------------

.PHONY: help hooks audit test format prettier fix-banners doctor workspace ci clean actions actions-logs actions-rerun

### ================================
### HELP & DOCUMENTATION
### ================================
help:
	_e=$$'\e'; \
	cmd() { printf "    $${_e}[36mmake %-22s$${_e}[0m %s\n" "$$1" "$$2"; }; \
	sec() { printf "\n  $${_e}[1;33m%s$${_e}[0m\n" "$$1"; }; \
	sub() { printf "  $${_e}[1;34m  ── %s ──$${_e}[0m\n" "$$1"; }; \
	printf "\n  $${_e}[1;37mUniversal Setup — Provisionamento Ativo de Sistemas Operacionais$${_e}[0m\n"; \
	printf "  ============================================================\n"; \
	sec "Setup & Ganchos:"; \
	cmd "hooks"          "Configura e aplica permissões canônicas em .githooks"; \
	sec "Auditoria & Qualidade:"; \
	cmd "test"           "Valida sintaxe POSIX em todas as receitas de provisionamento"; \
	cmd "audit"          "Executa a suíte de auditoria completa e quality gates"; \
	cmd "format"         "Formata documentações Markdown com Prettier"; \
	cmd "prettier"       "Formata documentações Markdown com Prettier"; \
	cmd "ci"             "Executa suite completa de CI local"; \
	sec "Diagnóstico & Limpeza:"; \
	cmd "doctor"         "Executa diagnóstico de saúde e sanity check pós-boot do sistema"; \
	cmd "workspace"      "Cria ~/Workspace e clona repositórios hub com make clone"; \
	cmd "clean"          "Remove artefatos temporários, caches e ambientes virtuais (.venv)"; \
	echo ""
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions" "Exibe o status dos últimos runs do GitHub Actions (gh)"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-logs" "Exibe os logs de falha dos últimos runs no GitHub Actions"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-rerun" "Re-executa apenas jobs falhos/cancelados no GitHub Actions"

### ================================
### GIT HOOKS & PERMISSIONS
### ================================
hooks:
	echo "🪝 Configurando ganchos Git (.githooks)..."
	chmod 0755 .githooks/pre-commit .githooks/commit-msg 2> "/dev/null" || true
	git config core.hooksPath .githooks 2> "/dev/null" || true
	echo "  ✅ Setup: core.hooksPath -> .githooks"

### ================================
### AUDIT & QUALITY GATES
### ================================
audit:
	echo "🔍 Executando suíte de auditoria do Setup..."
	PYTHONPYCACHEPREFIX="$${PYTHONPYCACHEPREFIX:-$$HOME/.cache/pycache}" PYTHONDONTWRITEBYTECODE=1 python3 .scripts/audit/all.py

test:
	echo "🧪 Validando sintaxe POSIX das receitas de provisionamento..."
	find . -name "*.sh" ! -path "*/.git/*" -exec sh -c 'for _f in "$$@"; do sh -n "$${_f}" || exit 1; done' sh {} +
	echo "🔍 Verificando ausência de __pycache__ e *.pyc no Setup..."
	if [ -n "$$(find . -type d -name "__pycache__" ! -path "*/.git/*")" ] || [ -n "$$(find . -type f -name "*.pyc" ! -path "*/.git/*")" ]; then \
		echo "❌ Erro: __pycache__ ou *.pyc encontrados!"; \
		exit 1; \
	fi
	echo "✅ Todas as receitas POSIX estão válidas!"

format: prettier
	echo "✅ Formatação concluída!"

prettier:
	echo "🎨 Formatando documentações e configurações com Prettier..."
	if command -v prettier > "/dev/null" 2>&1; then \
		prettier --write --ignore-unknown .; \
	elif command -v npx > "/dev/null" 2>&1; then \
		npx --yes prettier --write --ignore-unknown .; \
	else \
		echo "⚠️ Prettier não encontrado no PATH."; \
	fi

fix-banners:
	echo "📏 Normalizando réguas de banners de cabeçalho e seções..."
	PYTHONPYCACHEPREFIX="$${PYTHONPYCACHEPREFIX:-$$HOME/.cache/pycache}" PYTHONDONTWRITEBYTECODE=1 python3 .scripts/audit/banners.py --fix
	echo "✅ Réguas de banners normalizadas com sucesso!"

doctor:
	sh .scripts/audit/doctor.sh

workspace:
	sh common/vcs/workspace.sh

ci: test audit
	echo "🚀 Setup 100% aprovado no CI local!"

### ================================
### CLEANUP
### ================================
clean:
	echo "🧹 Limpando artefatos temporários, caches e ambientes virtuais..."
	rm -rf .venv bin/ build/ dist/ .tmp/ *.log
	find . -type d -name "__pycache__" -exec rm -rf {} + 2> "/dev/null" || true
	echo "✅ Workspace limpo!"

actions:
	@command -v gh > "/dev/null" 2>&1 || { printf '❌ GitHub CLI (gh) não encontrado no PATH.\n' >&2; exit 1; }
	@for id in $$(gh run list --limit 2 --json databaseId,workflowName --jq 'sort_by(.workflowName) | .[].databaseId'); do \
		gh run view "$$id"; \
	done

actions-logs:
	@command -v gh > "/dev/null" 2>&1 || { printf '❌ GitHub CLI (gh) não encontrado no PATH.\n' >&2; exit 1; }
	@for id in $$(gh run list --limit 2 --json databaseId,conclusion --jq '.[] | select(.conclusion == "failure" or .conclusion == "cancelled") | .databaseId'); do \
		gh run view "$$id" --log-failed; \
	done

actions-rerun:
	@command -v gh > "/dev/null" 2>&1 || { printf '❌ GitHub CLI (gh) não encontrado no PATH.\n' >&2; exit 1; }
	@for id in $$(gh run list --limit 2 --json databaseId,conclusion --jq '.[] | select(.conclusion == "failure" or .conclusion == "cancelled") | .databaseId'); do \
		gh run rerun "$$id" --failed; \
	done
