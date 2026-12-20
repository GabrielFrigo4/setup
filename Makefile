.POSIX:
.SILENT:
# template:sync

MAKEFLAGS += --no-print-directory -s

# template:sync:local:start header
# ----------------------------------------------------------------
# Makefile: Setup Provisioning
# ----------------------------------------------------------------
# template:sync:local:end header

PYTHON          ?= python3
PY_ENV           = PYTHONDONTWRITEBYTECODE=1 PYTHONUTF8=1 PYTHONIOENCODING=utf-8 PYTHON_LAZY_IMPORTS=all
PY               = $(PY_ENV) $(PYTHON) -B
TASKS            = $(PY) .scripts/tasks
UI               = sh .scripts/ui.sh
DOCTEST_OPTIONAL = if [ "$$($(TASKS) check-py 2> "/dev/null" || true)" = "ok" ]; then $(TASKS) doctest; else $(UI) info "Python 3.11+ ausente; pulando doctests."; fi

LOCAL_PHONY      =
ACTIONS_REPOS    = .
HOOKS_REPOS      = .
PRETTIER_REPOS   = .
CLEAN_ARGS       =
CLEAN_SUBDIRS    =
FORMAT_DEPS      =

# template:sync:local:start vars
CLEAN_ARGS       = --dir bin
LOCAL_PHONY      = audit test fix-banners doctor workspace ci
# template:sync:local:end vars

.PHONY: help hooks format prettier lint lint-format doctest clean actions actions-audit actions-logs actions-logs-all actions-rerun actions-cancel $(LOCAL_PHONY)

### ================================
### HELP & DOCUMENTATION
### ================================
# template:sync:local:start help
help:
	. ./.scripts/ui.sh; \
	_ui_help_header "Universal Setup — Provisionamento Ativo de Sistemas Operacionais"; \
	_ui_help_sec "Setup & Ganchos:"; \
	_ui_help_cmd "hooks"            "Configura e aplica permissões canônicas em .githooks"; \
	_ui_help_sec "Auditoria & Qualidade:"; \
	_ui_help_cmd "test"             "Valida sintaxe POSIX em todas as receitas de provisionamento"; \
	_ui_help_cmd "doctest"          "Executa doctests Python filtrados via AST"; \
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
# template:sync:local:end help

### ================================
### SHARED TASKS & HOOKS
### ================================
hooks:
	$(TASKS) hooks $(HOOKS_REPOS)

doctest:
	$(TASKS) doctest

format: $(FORMAT_DEPS) prettier

prettier:
	$(TASKS) prettier $(PRETTIER_REPOS)

lint:
	$(TASKS) prettier --check $(PRETTIER_REPOS)

lint-format: lint

clean:
	for _r in $(CLEAN_SUBDIRS) ""; do \
		if [ -n "$$_r" ] && [ -e "$$_r/Makefile" ]; then \
			(cd "$$_r" && $(MAKE) clean) 2> "/dev/null" || true; \
		fi; \
	done
	$(TASKS) clean $(CLEAN_ARGS)

### ================================
### GITHUB ACTIONS CLI
### ================================
actions:
	$(TASKS) actions summary $(ACTIONS_REPOS)

actions-audit:
	$(TASKS) actions audit $(ACTIONS_REPOS)

actions-logs:
	$(TASKS) actions logs-failed $(ACTIONS_REPOS)

actions-logs-all:
	$(TASKS) actions logs-all $(ACTIONS_REPOS)

actions-rerun:
	$(TASKS) actions rerun $(ACTIONS_REPOS)

actions-cancel:
	$(TASKS) actions cancel $(ACTIONS_REPOS)

# template:sync:local:start local
### ================================
### AUDIT & QUALITY GATES
### ================================
audit:
	$(TASKS) audit

test:
	$(UI) step "Validando sintaxe POSIX das receitas de provisionamento..."
	find . -name "*.sh" ! -path "*/.git/*" -exec sh -c 'for _f in "$$@"; do sh -n "$${_f}" || exit 1; done' sh {} +
	if [ "$$($(TASKS) check-py 2> "/dev/null" || true)" = "ok" ]; then \
		$(UI) sub "Executando testes unitários de common/vm (_vm)..."; \
		$(PY) -m unittest discover -s common/vm -p "test_*.py" -v; \
		$(PY) -m unittest discover -s test -p "test_*.py" -v; \
		$(TASKS) doctest; \
		$(UI) sub "Verificando ausência de __pycache__ e *.py[cod] no Setup..."; \
		$(TASKS) check-bytecode; \
	else \
		$(UI) warn "Python 3.11+ ausente; pulando testes unitários e doctests."; \
	fi
	$(UI) ok "Todas as receitas POSIX estão válidas"

fix-banners:
	$(UI) step "Normalizando réguas de banners de cabeçalho e seções..."
	$(PY) .scripts/audit/banners.py --fix
	$(UI) ok "Réguas de banners normalizadas"

doctor:
	sh .scripts/audit/doctor.sh

workspace:
	sh common/vcs/workspace.sh

ci: test audit
	$(UI) ok "Setup 100% aprovado no CI local"
# template:sync:local:end local
