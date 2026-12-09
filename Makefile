.POSIX:
.SILENT:

MAKEFLAGS += --no-print-directory -s

# ----------------------------------------------------------------
# Makefile: Setup Provisioning
# ----------------------------------------------------------------

.PHONY: help hooks audit test format prettier fix-banners doctor workspace ci clean actions actions-logs actions-rerun actions-audit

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
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions" "Exibe o status dos últimos runs do GitHub Actions (gh)"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-logs" "Exibe os logs de falha dos últimos runs no GitHub Actions"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-rerun" "Re-executa apenas jobs falhos/cancelados no GitHub Actions"
	@printf "  \x1b[1;32m%-16s\x1b[0m %s\n" "actions-audit" "Auditoria completa de CI/CD (7 OSes, logs e benchmarks)"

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
	if ! command -v gh > "/dev/null" 2>&1; then \
		echo "Erro: GitHub CLI (gh) não encontrado."; \
		exit 1; \
	fi
	for _r in $(ACTIONS_REPOS); do \
		[ -e "$$_r/.git" ] || continue; \
		if [ "$(ACTIONS_REPOS)" != "." ]; then printf "\n=== %s ===\n" "$$_r"; fi; \
		( \
			cd "$$_r" && \
			for _id in $$(gh run list --limit 10 --json databaseId,workflowName --jq 'group_by(.workflowName) | map(max_by(.databaseId)) | sort_by(.workflowName) | .[].databaseId'); do \
				gh run view "$$_id"; \
			done \
		); \
	done

actions-logs:
	if ! command -v gh > "/dev/null" 2>&1; then \
		echo "Erro: GitHub CLI (gh) não encontrado."; \
		exit 1; \
	fi
	for _r in $(ACTIONS_REPOS); do \
		[ -e "$$_r/.git" ] || continue; \
		if [ "$(ACTIONS_REPOS)" != "." ]; then printf "\n=== %s ===\n" "$$_r"; fi; \
		( \
			cd "$$_r" && \
			for _id in $$(gh run list --limit 10 --json databaseId,workflowName,conclusion --jq 'group_by(.workflowName) | map(max_by(.databaseId)) | sort_by(.workflowName) | .[] | select(.conclusion=="failure" or .conclusion=="cancelled") | .databaseId'); do \
				gh run view "$$_id" --log-failed; \
			done \
		); \
	done

actions-rerun:
	if ! command -v gh > "/dev/null" 2>&1; then \
		echo "Erro: GitHub CLI (gh) não encontrado."; \
		exit 1; \
	fi
	for _r in $(ACTIONS_REPOS); do \
		[ -e "$$_r/.git" ] || continue; \
		if [ "$(ACTIONS_REPOS)" != "." ]; then printf "\n=== %s ===\n" "$$_r"; fi; \
		( \
			cd "$$_r" && \
			for _id in $$(gh run list --limit 10 --json databaseId,workflowName,conclusion --jq 'group_by(.workflowName) | map(max_by(.databaseId)) | sort_by(.workflowName) | .[] | select(.conclusion=="failure" or .conclusion=="cancelled") | .databaseId'); do \
				gh run rerun "$$_id" --failed; \
			done \
		); \
	done

actions-audit:
	if ! command -v gh > "/dev/null" 2>&1; then \
		echo "Erro: GitHub CLI (gh) não encontrado."; \
		exit 1; \
	fi
	PYTHONDONTWRITEBYTECODE=1 python3 -c 'import json, os, re, subprocess, sys; OS = {"Linux": 1, "FreeBSD": 2, "OpenBSD": 3, "NetBSD": 4, "illumos": 5, "macOS": 6, "Windows": 7}; SIG = re.compile(r"(\b\d+(?:\.\d+)?\s*ms\b|ULTRA|PASS|WARN|APROVADO|REPROVADO|Daemon smoke OK|Elisp lint passed|OK: test-|Benchmark completed|Detected OS:|Todos os loaders|Todos os testes)"); NOISE = re.compile(r"(cache\.restoreCache|Skip cache|apt-get|Failed to fetch|qemu-system|ipxe-qemu|warning: terminate)"); gh = lambda c, *a: subprocess.run(["gh", *a], cwd=c, capture_output=True, text=True); ok = lambda n: next(((v, n) for k, v in OS.items() if k in n), (99, n)); ic = lambda c: "✅" if c == "success" else ("❌" if c in ("failure", "cancelled") else "⏳"); repos = [r for r in sys.argv[1:] if os.path.exists(os.path.join(r, ".git"))]; fails = [0]; [(print("\n==================== {} ====================".format(r)), (lambda p: print("  [ERRO gh] " + p.stderr.strip()) if p.returncode != 0 else (lambda lt: [(print("\n  [{}] run {} | status={} | conclusion={} | {}".format(w, lt[w]["databaseId"], lt[w].get("status", "?"), lt[w].get("conclusion") or "running", lt[w].get("displayTitle", ""))), (lambda jp: [((lambda jn, js, jc, jid, s, e: (print("    {} {:<26} | {}/{} | {} -> {}".format(ic(jc), jn, js, jc, s, e)), (fails.__setitem__(0, fails[0] + 1), (lambda fl: fl and (print("       [LOG FAILED - ultimas 35 linhas]"), [print("         " + ln) for ln in fl]))([ln for ln in gh(r, "run", "view", "--job", jid, "--log-failed").stdout.splitlines() if ln.strip()][-35:])) if jc in ("failure", "cancelled") else ((lambda hs: hs and (print("       [SINAIS / BENCHMARKS]"), [print("         " + ln[-160:]) for ln in hs]))([ln for ln in gh(r, "run", "view", "--job", jid, "--log").stdout.splitlines() if SIG.search(ln) and not NOISE.search(ln) and "[group]" not in ln and "[endgroup]" not in ln][-10:]) if w in ("Tests", "Test") and js == "completed" else None)))(j.get("name", "?"), j.get("status", "?"), j.get("conclusion") or "running", str(j["databaseId"]), (j.get("startedAt") or "")[11:19], (j.get("completedAt") or "")[11:19])) for j in sorted(json.loads(jp.stdout).get("jobs", []), key=lambda x: ok(x.get("name", "")))] if jp.stdout.strip() else None)(gh(r, "run", "view", str(lt[w]["databaseId"]), "--json", "jobs"))) for w in sorted(lt)])({w: max([x for x in json.loads(p.stdout) if x.get("workflowName", "?") == w], key=lambda x: x["databaseId"]) for w in {x.get("workflowName", "?") for x in json.loads(p.stdout)}}))(gh(r, "run", "list", "--limit", "10", "--json", "databaseId,workflowName,status,conclusion,displayTitle"))) for r in repos]; print("\nResumo: {} repo(s) auditado(s) | {} job(s) com falha/cancelamento".format(len(repos), fails[0]))' $(ACTIONS_REPOS)