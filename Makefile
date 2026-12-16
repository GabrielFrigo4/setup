.POSIX:
.SILENT:

MAKEFLAGS += --no-print-directory -s

# ----------------------------------------------------------------
# Makefile: Setup Provisioning
# ----------------------------------------------------------------

.PHONY: actions actions-audit actions-logs actions-logs-all actions-rerun actions-cancel help hooks audit test format prettier fix-banners doctor workspace ci clean

ACTIONS_REPOS = .
UI            = sh .scripts/ui.sh

### ================================
### HELP & DOCUMENTATION
### ================================
help:
	. ./.scripts/ui.sh; \
	_ui_help_header "Universal Setup — Provisionamento Ativo de Sistemas Operacionais"; \
	_ui_help_sec "Setup & Ganchos:"; \
	_ui_help_cmd "hooks"            "Configura e aplica permissões canônicas em .githooks"; \
	_ui_help_sec "Auditoria & Qualidade:"; \
	_ui_help_cmd "test"             "Valida sintaxe POSIX em todas as receitas de provisionamento"; \
	_ui_help_cmd "audit"            "Executa a suíte de auditoria completa e quality gates"; \
	_ui_help_cmd "format"           "Formata documentações Markdown com Prettier"; \
	_ui_help_cmd "prettier"         "Formata documentações Markdown com Prettier"; \
	_ui_help_cmd "ci"               "Executa suíte completa de CI local"; \
	_ui_help_sec "Diagnóstico & Limpeza:"; \
	_ui_help_cmd "doctor"           "Executa diagnóstico de saúde e sanity check pós-boot do sistema"; \
	_ui_help_cmd "workspace"        "Cria ~/Workspace e clona repositórios hub com make clone"; \
	_ui_help_cmd "clean"            "Remove artefatos temporários, caches e ambientes virtuais (.venv)"; \
	_ui_help_sec "CI/CD & GitHub Actions:"; \
	_ui_help_cmd "actions"          "Resumo enxuto dos últimos runs de CI/CD (via gh)"; \
	_ui_help_cmd "actions-audit"    "Auditoria estruturada de CI/CD (jobs, falhas e sinais)"; \
	_ui_help_cmd "actions-logs"     "Exibe logs de falha dos últimos runs (via gh)"; \
	_ui_help_cmd "actions-logs-all" "Exibe log completo de todos os últimos runs (via gh)"; \
	_ui_help_cmd "actions-rerun"    "Re-executa apenas jobs falhos/cancelados"; \
	_ui_help_cmd "actions-cancel"   "Cancela todos os runs ativos/travados"; \
	printf '\n'

### ================================
### GIT HOOKS & PERMISSIONS
### ================================
hooks:
	$(UI) step "Configurando ganchos Git (.githooks)..."
	chmod 0755 .githooks/pre-commit .githooks/commit-msg 2> "/dev/null" || true
	git config core.hooksPath .githooks 2> "/dev/null" || true
	$(UI) ok "Setup: core.hooksPath -> .githooks"

### ================================
### AUDIT & QUALITY GATES
### ================================
audit:
	$(UI) step "Executando suíte de auditoria do Setup..."
	PYTHONPYCACHEPREFIX="$${PYTHONPYCACHEPREFIX:-$$HOME/.cache/pycache}" PYTHONDONTWRITEBYTECODE=1 python3 .scripts/audit/all.py

test:
	$(UI) step "Validando sintaxe POSIX das receitas de provisionamento..."
	find . -name "*.sh" ! -path "*/.git/*" -exec sh -c 'for _f in "$$@"; do sh -n "$${_f}" || exit 1; done' sh {} +
	if command -v python3 > "/dev/null" 2>&1; then \
		$(UI) sub "Executando testes unitários de common/vm (_vm)..."; \
		PYTHONDONTWRITEBYTECODE=1 python3 -B -m unittest discover -s common/vm -p "test_*.py" -v; \
	else \
		$(UI) warn "python3 ausente; pulando testes unitários de common/vm."; \
	fi
	$(UI) sub "Verificando ausência de __pycache__ e *.pyc no Setup..."
	if [ -n "$$(find . -type d -name "__pycache__" ! -path "*/.git/*")" ] || [ -n "$$(find . -type f -name "*.pyc" ! -path "*/.git/*")" ]; then \
		$(UI) err "__pycache__ ou *.pyc encontrados!"; \
		exit 1; \
	fi
	$(UI) ok "Todas as receitas POSIX estão válidas"

format: prettier
	$(UI) ok "Formatação concluída"

prettier:
	$(UI) step "Formatando documentações e configurações com Prettier..."
	if command -v prettier > "/dev/null" 2>&1; then \
		prettier --write --ignore-unknown .; \
	elif command -v npx > "/dev/null" 2>&1; then \
		npx --yes prettier --write --ignore-unknown .; \
	else \
		$(UI) warn "Prettier não encontrado no PATH."; \
	fi

fix-banners:
	$(UI) step "Normalizando réguas de banners de cabeçalho e seções..."
	PYTHONPYCACHEPREFIX="$${PYTHONPYCACHEPREFIX:-$$HOME/.cache/pycache}" PYTHONDONTWRITEBYTECODE=1 python3 .scripts/audit/banners.py --fix
	$(UI) ok "Réguas de banners normalizadas"

doctor:
	sh .scripts/audit/doctor.sh

workspace:
	sh common/vcs/workspace.sh

ci: test audit
	$(UI) ok "Setup 100% aprovado no CI local"

### ================================
### CLEANUP
### ================================
clean:
	$(UI) step "Limpando artefatos temporários, caches e ambientes virtuais..."
	rm -rf .venv bin/ build/ dist/ .tmp/ *.log
	find . -type d -name "__pycache__" -exec rm -rf {} + 2> "/dev/null" || true
	$(UI) ok "Workspace limpo"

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
