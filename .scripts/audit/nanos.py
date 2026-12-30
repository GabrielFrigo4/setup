#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Nano Script Fragility & Budget Integrity Auditor
# ----------------------------------------------------------------
"""
Audit Nano Scripts: Varredura de integridade contra micro-scripts excessivamente fragmentados.
Filosofia: Orçamento de Linhas (Regra 8 - 16 - 128 - 256).
- Piso Rígido: < 8 linhas (Erro Fatal)
- Averiguação (Aviso): 8 a 16 linhas (Candidatos à consolidação temática)
- Faixa Canônica: 16 a 128 linhas
"""

import os
import re
import sys
import argparse
from collections import defaultdict

DEFAULT_WHITELIST = set()
_IGNORED_LINE_RX = re.compile(
    r"^(?:#|rem(?:\s|$)|@echo(?:\s|$)|\[CmdletBinding\(\)\])",
    re.IGNORECASE,
)


def _configure_stdio():
    """Reconfigure stdout and stderr to UTF-8 with replacement when supported."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            try:
                reconfigure(encoding="utf-8", errors="replace")
            except (OSError, ValueError):
                pass


IGNORE_DIRS = {
    ".git",
    "_OLD_",
    ".venv",
    "venv",
    "node_modules",
    "__pycache__",
    ".system_generated",
    "build",
    "dist",
    "target",
}


def scan_nano_scripts(root_dir, hard_min=8, soft_min=16, whitelist=None):
    if whitelist is None:
        whitelist = set()

    fatal_nanos = []
    warning_scripts = []
    regular_scripts = []

    for root, dirs, files in os.walk(root_dir):
        dirs[:] = [d for d in dirs if d not in IGNORE_DIRS]
        for f in sorted(files):
            if f.endswith((".sh", ".cmd", ".ps1")):
                rel_path = os.path.relpath(os.path.join(root, f), root_dir)
                full_path = os.path.join(root, f)
                with open(full_path, "r", encoding="utf-8", errors="ignore") as file:
                    raw_lines = file.readlines()
                total_lines = len(raw_lines)
                lines = [
                    line.strip()
                    for line in raw_lines
                    if line.strip() and not _IGNORED_LINE_RX.match(line.strip())
                ]

                rel_norm = rel_path.replace("\\", "/")
                is_whitelisted = rel_norm in whitelist or rel_path in whitelist
                if total_lines < hard_min:
                    fatal_nanos.append((total_lines, len(lines), rel_path, is_whitelisted))
                elif total_lines <= soft_min:
                    warning_scripts.append((total_lines, len(lines), rel_path, is_whitelisted))
                else:
                    regular_scripts.append((total_lines, len(lines), rel_path))

    fatal_nanos.sort(key=lambda x: x[0])
    warning_scripts.sort(key=lambda x: x[0])
    return fatal_nanos, warning_scripts, regular_scripts


def main():
    _configure_stdio()
    parser = argparse.ArgumentParser(description="Auditor de Micro-scripts / Nano-scripts")
    parser.add_argument("--hard-min", type=int, default=8, help="Piso mínimo rígido por script (padrão: 8)")
    parser.add_argument("--soft-min", type=int, default=16, help="Limite de averiguação por script (padrão: 16)")
    parser.add_argument("--all", action="store_true", help="Exibe todos os scripts auditados")
    parser.add_argument("--root", default="", help="Diretório raiz do repositório (padrão: ../..)")
    args = parser.parse_args()

    default_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    root_dir = os.path.abspath(args.root) if args.root else default_root
    fatal_nanos, warning_scripts, regular_scripts = scan_nano_scripts(
        root_dir, hard_min=args.hard_min, soft_min=args.soft_min, whitelist=DEFAULT_WHITELIST)

    total_scanned = len(fatal_nanos) + len(warning_scripts) + len(regular_scripts)
    print("=" * 80)
    print(f"AUDITORIA DE NANO-SCRIPTS (Erro Fatal: < {args.hard_min} | Aviso: <= {args.soft_min} linhas)")
    print(f"Total de scripts escaneados: {total_scanned}")
    print("=" * 80)

    unapproved_fatal = [n for n in fatal_nanos if not n[3]]
    approved_fatal = [n for n in fatal_nanos if n[3]]

    if approved_fatal:
        print("\nExceções Permitidas:")
        for total, code, path, _ in approved_fatal:
            print(f"   [WHITELIST] {total:2d} linhas ({code:2d} cód) -> {path}")

    if warning_scripts:
        print(f"\n⚠️  {len(warning_scripts)} SCRIPTS EM ZONA DE AVERIGUAÇÃO ({args.hard_min} a {args.soft_min} linhas) - CANDIDATOS À CONSOLIDAÇÃO TEMÁTICA:\n")
        by_folder = defaultdict(list)
        for total, code, path, _ in warning_scripts:
            parent = os.path.dirname(path)
            by_folder[parent].append((total, code, path))

        for parent, items in sorted(by_folder.items()):
            print(f"📁 {parent}/ ({len(items)} scripts):")
            for total, code, path in items:
                name = os.path.basename(path)
                print(f"   • {total:2d} linhas ({code:2d} cód) -> {name}")
            print()

    if unapproved_fatal:
        print(f"\n❌ ERRO FATAL: {len(unapproved_fatal)} NANO-SCRIPTS INADMISSÍVEIS (< {args.hard_min} linhas):")
        for total, code, path, _ in unapproved_fatal:
            print(f"   {total:2d} linhas -> {path}")
        sys.exit(1)
    else:
        print(f"\nSUCESSO: Nenhum nano-script fatal encontrado (todos >= {args.hard_min} linhas).")
        sys.exit(0)


if __name__ == "__main__":
    main()
