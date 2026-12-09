.POSIX:
.SILENT:

MAKEFLAGS += --no-print-directory -s

# ----------------------------------------------------------------
# Makefile: Setup Provisioning
# ----------------------------------------------------------------

.PHONY: actions actions-audit actions-logs actions-logs-all actions-rerun actions-cancel help hooks audit test format prettier fix-banners doctor workspace ci clean

ACTIONS_REPOS = .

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
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions" "Resumo enxuto dos últimos runs de CI/CD (via gh)"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-audit" "Auditoria estruturada de CI/CD (jobs, falhas e sinais)"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-logs" "Exibe logs de falha dos últimos runs (via gh)"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-logs-all" "Exibe log completo de todos os últimos runs (via gh)"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-rerun" "Re-executa apenas jobs falhos/cancelados"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-cancel" "Cancela todos os runs ativos/travados"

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

### ================================
### GITHUB ACTIONS CLI
### ================================
actions:
	PYTHONDONTWRITEBYTECODE=1 python3 .scripts/actions.py summary $(ACTIONS_REPOS)

actions-audit:
	PYTHONDONTWRITEBYTECODE=1 python3 .scripts/actions.py audit $(ACTIONS_REPOS)

actions-logs:
	PYTHONDONTWRITEBYTECODE=1 python3 .scripts/actions.py logs-failed $(ACTIONS_REPOS)

actions-logs-all:
	PYTHONDONTWRITEBYTECODE=1 python3 .scripts/actions.py logs-all $(ACTIONS_REPOS)

actions-rerun:
	PYTHONDONTWRITEBYTECODE=1 python3 .scripts/actions.py rerun $(ACTIONS_REPOS)

actions-cancel:
	PYTHONDONTWRITEBYTECODE=1 python3 .scripts/actions.py cancel $(ACTIONS_REPOS)