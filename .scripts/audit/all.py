#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Repository Quality & Architecture Static Audit Runner
# ----------------------------------------------------------------
"""Orchestrate the canonical static audit suite for a target repository."""

from __future__ import annotations

import argparse
import os
import subprocess
import sys

SCRIPTS = [
    ("monoliths.py", ".scripts/audit/monoliths.py", "Controle de Monólitos (<= 256 linhas)"),
    ("nanos.py", ".scripts/audit/nanos.py", "Controle de Micro-scripts (>= 8 linhas)"),
    ("syntax.py", ".scripts/audit/syntax.py", "Sintaxe POSIX, Shebangs & Diretrizes Shell"),
    ("banners.py", ".scripts/audit/banners.py", "Geometria de Banners & Réguas (32/64 cols)"),
    ("comments.py", ".scripts/audit/comments.py", "Arquitetura de Comentários & Taxonomia"),
    ("links.py", ".scripts/audit/links.py", "Integridade de Links Relativos (.md)"),
    ("formats.py", ".scripts/audit/formats.py", "Validação de Formatos (JSON, YAML, PS1, REG)"),
    ("skills.py", ".scripts/audit/skills.py", "Orçamento e Integridade de Skills (16-128-256)"),
    ("tone.py", ".scripts/audit/tone.py", "Tom Técnico, Economia de Tokens & Escapes ANSI"),
    ("ci.py", ".scripts/audit/ci.py", "Padronização CI/CD & Matriz Canônica (7 OSes)"),
]


def _configure_stdio() -> None:
    """Reconfigure stdout and stderr to UTF-8 with replacement when supported."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            try:
                reconfigure(encoding="utf-8", errors="replace")
            except (OSError, ValueError):
                pass


def _child_env() -> dict[str, str]:
    """Return a clean environment enforcing UTF-8 and zero Python bytecode."""
    env = dict(os.environ)
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PYTHONUTF8"] = "1"
    env["PYTHONIOENCODING"] = "utf-8"
    env["PYTHON_LAZY_IMPORTS"] = "all"
    return env


def build_parser() -> argparse.ArgumentParser:
    """Construct the CLI argument parser for ``all.py``."""
    parser = argparse.ArgumentParser(
        prog="all.py",
        description="Executa a suíte completa de auditoria estática em um repositório.",
    )
    parser.add_argument(
        "--root",
        default="",
        help="Diretório raiz do repositório auditado (padrão: ../..).",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    """Run all canonical static audit modules against the target repository.

    Args:
        argv: Optional CLI argument list (defaults to ``sys.argv[1:]``).

    Returns:
        ``0`` when every audit passes, ``1`` on any failure, or ``2`` when
        ``--root`` does not point to an existing directory.
    """
    _configure_stdio()
    args = build_parser().parse_args(argv)
    script_dir = os.path.dirname(os.path.abspath(__file__))
    default_root = os.path.abspath(os.path.join(script_dir, "../.."))
    repo_root = os.path.abspath(args.root) if args.root else default_root

    if not os.path.isdir(repo_root):
        print(f"ERRO: diretório raiz não encontrado: {repo_root}", file=sys.stderr)
        return 2

    env = _child_env()
    results = []
    overall_success = True

    print("\n" + "=" * 80)
    print(f"🚀 INICIANDO SUITE COMPLETA DE AUDITORIA DO REPOSITÓRIO ({repo_root})")
    print("=" * 80 + "\n", flush=True)

    for name, _, desc in SCRIPTS:
        full_path = os.path.join(script_dir, name)
        print(f"▶️  Executando {name:14s} ({desc})...", flush=True)
        res = subprocess.run(
            [sys.executable, "-B", full_path, "--root", repo_root],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            env=env,
        )
        is_ok = res.returncode == 0
        results.append((name, desc, is_ok, res.stdout, res.stderr))
        if not is_ok:
            overall_success = False

    print("\n" + "=" * 80)
    print("📊 RESUMO GERAL DA AUDITORIA")
    print("=" * 80)

    for name, desc, is_ok, stdout, stderr in results:
        status_icon = "✅ APROVADO" if is_ok else "❌ FALHOU"
        print(f"  {status_icon:12s} | {name:14s} | {desc}")
        if not is_ok:
            print("\n--- DETALHES DA FALHA ---")
            detail = "\n".join(part for part in (stdout.strip(), stderr.strip()) if part)
            print(detail)
            print("-------------------------\n")

    print("=" * 80)
    if overall_success:
        print("🎉 SUCESSO: 100% dos testes de auditoria foram aprovados!")
        print("=" * 80 + "\n")
        return 0
    print("⚠️  ATENÇÃO: Foram encontradas inconformidades nos testes acima.")
    print("=" * 80 + "\n")
    return 1


if __name__ == "__main__":
    sys.exit(main())
