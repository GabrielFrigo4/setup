#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Banner & Section Ruler Geometry Validator
# ----------------------------------------------------------------
"""
Valida a geometria estrutural de banners (réguas de 32 e 64) e não-vazamento.
"""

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


def check_file(full_path, repo_root, fix=False):
    rel_path = os.path.relpath(full_path, repo_root)
    with open(full_path, "r", encoding="utf-8", errors="ignore") as f:
        lines = [line.rstrip("\r\n") for line in f]

    issues = []
    modified = False

    for idx, line in enumerate(lines):
        line_no = idx + 1

        m_sec = re.match(r"^###\s+(=+|-+)$", line)
        if m_sec:
            syms = m_sec.group(1)
            char = syms[0]
            if len(syms) != 32:
                issues.append(
                    f"L{line_no}: Régua de seção possui {len(syms)} caracteres (esperado 32): {line}"
                )
                if fix:
                    lines[idx] = f"### {char * 32}"
                    modified = True
            continue

        prev_line = lines[idx - 1] if idx > 0 else ""
        next_line = lines[idx + 1] if idx + 1 < len(lines) else ""
        is_prev_delim = bool(re.match(r"^###\s+(=|-){20,}$", prev_line))
        is_next_delim = bool(re.match(r"^###\s+(=|-){20,}$", next_line))

        if (is_prev_delim or is_next_delim) and line.startswith("### "):
            title = line[4:]
            if len(title) > 32:
                issues.append(
                    f"L{line_no}: Título vazou a régua de 32 caracteres ({len(title)} cols): '{title}'"
                )
            if re.search(r"[\(\)\[\]]", title):
                issues.append(
                    f"L{line_no}: Título da seção contém parênteses/colchetes: '{title}'"
                )
            has_lower = any(ch.islower() for ch in title)
            if has_lower:
                issues.append(
                    f"L{line_no}: Título da seção contém letras minúsculas (exigido MAIÚSCULO): '{title}'"
                )
            has_invalid = any(
                not (ch.isalnum() or ch.isspace() or ch in "&/-._+")
                for ch in title
            )
            if has_invalid and not has_lower and not re.search(r"[\(\)\[\]]", title):
                issues.append(
                    f"L{line_no}: Título da seção contém caracteres inválidos: '{title}'"
                )
            continue

        if idx < 6:
            m_hdr = re.match(r"^#\s+(-+)$", line)
            if m_hdr:
                dashes = m_hdr.group(1)
                if len(dashes) >= 20 and len(dashes) != 64:
                    issues.append(
                        f"L{line_no}: Régua de cabeçalho possui {len(dashes)} hífens (esperado 64): {line}"
                    )
                    if fix:
                        lines[idx] = f"# {'-' * 64}"
                        modified = True
                continue

            is_prev_hdr = bool(re.match(r"^#\s+-{60,}$", prev_line))
            is_next_hdr = bool(re.match(r"^#\s+-{60,}$", next_line))
            if (is_prev_hdr or is_next_hdr) and line.startswith("# "):
                title = line[2:]
                if len(title) > 64:
                    issues.append(
                        f"L{line_no}: Título de cabeçalho vazou a régua de 64 hífens ({len(title)} cols): '{title}'"
                    )

    if fix and modified:
        with open(full_path, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(lines) + "\n")

    return rel_path, issues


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


def main():
    """Validate or fix banner ruler geometry across a repository or explicit files."""
    _configure_stdio()
    parser = argparse.ArgumentParser(description="Auditor de geometria de banners e réguas.")
    parser.add_argument("--fix", action="store_true", help="Normaliza réguas automaticamente.")
    parser.add_argument("--root", default="", help="Diretório raiz do repositório (padrão: ../..).")
    parser.add_argument("files", nargs="*", help="Arquivos específicos a validar.")
    parsed = parser.parse_args()
    default_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    repo_root = os.path.abspath(parsed.root) if parsed.root else default_root
    fix_mode = parsed.fix

    script_files = []
    if parsed.files:
        for arg in parsed.files:
            full = os.path.abspath(arg)
            if os.path.isfile(full):
                script_files.append(full)
    else:
        for root, dirs, files in os.walk(repo_root):
            dirs[:] = [d for d in dirs if d not in IGNORE_DIRS]
            for f in sorted(files):
                if f.endswith((".sh", ".ps1")):
                    script_files.append(os.path.join(root, f))

    print("=" * 80)
    print(f"AUDITORIA DE GEOMETRIA DE BANNERS & NÃO-VAZAMENTO ({len(script_files)} scripts)")
    print("=" * 80)

    failed = 0
    for full_path in script_files:
        rel_path, issues = check_file(full_path, repo_root, fix=fix_mode)
        if issues:
            failed += 1
            print(f"\n❌ {rel_path}:")
            for iss in issues:
                print(f"   • {iss}")

    if failed > 0:
        print(f"\nFALHA: {failed} script(s) com réguas fora do padrão ou títulos vazados.")
        sys.exit(1)
    else:
        print(f"\nSUCESSO: 100% dos {len(script_files)} scripts respeitam as réguas de 32 e 64!")
        sys.exit(0)


if __name__ == "__main__":
    main()
