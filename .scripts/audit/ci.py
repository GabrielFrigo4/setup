#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Audit: CI/CD Workflow Symmetry, OS Matrix Order & Runner Standards
# ----------------------------------------------------------------

import argparse
import os
import re
import sys


def _configure_stdio():
    """Reconfigure stdout and stderr to UTF-8 with replacement when supported."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            try:
                reconfigure(encoding="utf-8", errors="replace")
            except (OSError, ValueError):
                pass


_configure_stdio()

try:
    import yaml
except ImportError:
    if os.environ.get("CI") or os.environ.get("GITHUB_ACTIONS"):
        print("ERRO: PyYAML ausente em ambiente CI; auditoria de CI/CD obrigatória.", file=sys.stderr)
        sys.exit(1)
    print("AVISO: PyYAML ausente; pulando auditoria de CI/CD.")
    sys.exit(0)

CANONICAL_OS_ORDER = [
    ("linux", "🐧 Linux (Ubuntu)"),
    ("freebsd", "😈 FreeBSD"),
    ("openbsd", "🐡 OpenBSD"),
    ("netbsd", "🚩 NetBSD"),
    ("illumos", "☀️ illumos (OmniOS)"),
    ("macos", "🍎 macOS (Darwin)"),
    ("windows", "🪟 Windows"),
]
CANONICAL_OS_MAP = dict(CANONICAL_OS_ORDER)
CANONICAL_OS_IDS = [k for k, _ in CANONICAL_OS_ORDER]
LEGACY_OS_IDS = {"test-omnios", "omnios", "ubuntu", "win", "darwin"}
FORBIDDEN_VM_KEYS = {"release", "mem", "cpu"}
FORBIDDEN_RUNNERS = {"ubuntu-24.04", "ubuntu-22.04", "ubuntu-20.04"}


def _as_str_list(value):
    """Normalize a scalar or list YAML field to a list of strings."""
    if isinstance(value, list):
        return [str(item) for item in value]
    if value is None or value == "":
        return []
    return [str(value)]


def audit_workflow(path, rel_path, errors):
    try:
        with open(path, "r", encoding="utf-8") as fp:
            data = yaml.safe_load(fp)
    except (OSError, UnicodeDecodeError, yaml.YAMLError) as exc:
        errors.append(f"{rel_path}: YAML inválido ou ilegível ({exc})")
        return
    if not isinstance(data, dict):
        return

    fname = os.path.basename(path)
    jobs = data.get("jobs") or {}
    if not isinstance(jobs, dict):
        return

    if fname == "test.yml" and data.get("name") != "Tests":
        errors.append(f"{rel_path}: workflow name deve ser 'Tests' (atual: {data.get('name')!r})")

    for jid, jcfg in jobs.items():
        if not isinstance(jcfg, dict):
            continue
        for runner in _as_str_list(jcfg.get("runs-on")):
            if runner in FORBIDDEN_RUNNERS:
                errors.append(f"{rel_path} [{jid}]: runner fixado ({runner}); use ubuntu-latest")
        for step in jcfg.get("steps") or []:
            if not isinstance(step, dict):
                continue
            uses = str(step.get("uses") or "")
            if uses.startswith("actions/checkout@v") and not re.match(
                r"^actions/checkout@v(?:5|6|7)(?:\.\d+)*$", uses
            ):
                errors.append(f"{rel_path} [{jid}]: checkout desatualizado ({uses}); use actions/checkout@v7")
            w = step.get("with") or {}
            if isinstance(w, dict):
                for nv in _as_str_list(w.get("node-version")):
                    if nv and nv[0].isdigit() and not nv.endswith(".x"):
                        errors.append(f"{rel_path} [{jid}]: node-version fixado ({nv}); use 'lts/*'")
                for pv in _as_str_list(w.get("python-version")):
                    if pv and pv[0].isdigit() and not pv.endswith(".x"):
                        errors.append(f"{rel_path} [{jid}]: python-version fixado ({pv}); use '3.x'")
                for gv in _as_str_list(w.get("go-version")):
                    if gv and gv[0].isdigit() and not gv.endswith(".x"):
                        errors.append(f"{rel_path} [{jid}]: go-version fixado ({gv}); use 'stable'")
            if uses.startswith("vmactions/"):
                w = step.get("with") or {}
                if isinstance(w, dict):
                    bad = sorted(FORBIDDEN_VM_KEYS.intersection(w.keys()))
                    if bad:
                        errors.append(f"{rel_path} [{jid}]: chaves hardcoded proibidas em {uses}: {', '.join(bad)}")

    if fname not in ("test.yml", "test-matrix.yml"):
        return

    job_ids = list(jobs.keys())
    legacy_found = [j for j in job_ids if j in LEGACY_OS_IDS]
    for j in legacy_found:
        errors.append(f"{rel_path}: job_id legado '{j}' (use taxonomia canônica: {', '.join(CANONICAL_OS_IDS)})")

    os_jobs = [j for j in job_ids if j in CANONICAL_OS_MAP]
    if not os_jobs:
        return

    extra_jobs = [j for j in job_ids if j not in CANONICAL_OS_MAP]
    if extra_jobs:
        errors.append(
            f"{rel_path}: jobs fora da matriz canônica de 7 SOs: {', '.join(extra_jobs)} "
            f"(mova auditorias estáticas para ci.yml ou para dentro do job linux)"
        )

    missing = [j for j in CANONICAL_OS_IDS if j not in os_jobs]
    if missing:
        errors.append(f"{rel_path}: matriz multi-OS incompleta; faltam: {', '.join(missing)}")

    if os_jobs != [j for j in CANONICAL_OS_IDS if j in os_jobs]:
        errors.append(
            f"{rel_path}: ordem dos jobs fora do padrão "
            f"(esperado: {' -> '.join(CANONICAL_OS_IDS)}; atual: {' -> '.join(os_jobs)})"
        )

    for jid in os_jobs:
        expected_name = CANONICAL_OS_MAP[jid]
        actual_name = (jobs.get(jid) or {}).get("name")
        if actual_name != expected_name:
            errors.append(f"{rel_path} [{jid}]: name fora do padrão (esperado: {expected_name!r}; atual: {actual_name!r})")


def main():
    """Audit GitHub Actions workflows for canonical OS matrix and runner standards."""
    parser = argparse.ArgumentParser(description="Auditor de padronização CI/CD.")
    parser.add_argument("--root", default="", help="Diretório raiz do repositório (padrão: ../..).")
    args = parser.parse_args()
    default_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    repo_root = os.path.abspath(args.root) if args.root else default_root
    wf_dir = os.path.join(repo_root, ".github", "workflows")
    errors = []

    if os.path.isdir(wf_dir):
        for fname in sorted(os.listdir(wf_dir)):
            if fname.endswith((".yml", ".yaml")):
                full = os.path.join(wf_dir, fname)
                if os.path.isfile(full):
                    audit_workflow(full, f".github/workflows/{fname}", errors)

    if errors:
        print("❌ ERROS DE PADRONIZAÇÃO CI/CD DETECTADOS:")
        for err in errors:
            print(f"  - {err}")
        sys.exit(1)

    print("✅ CI/CD workflows em conformidade com a taxonomia e ordem canônica.")
    sys.exit(0)


if __name__ == "__main__":
    main()
