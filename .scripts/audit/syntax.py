#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Shell Script POSIX Syntax & Defensive Rules Auditor
# ----------------------------------------------------------------

import argparse
import os
import re
import subprocess
import sys


def check_script(full_path, repo_root, fix=False):
    rel_path = os.path.relpath(full_path, repo_root)
    issues = []

    res = subprocess.run(["sh", "-n", full_path],
                         capture_output=True, text=True)
    if res.returncode != 0:
        issues.append(f"Sintaxe POSIX inválida: {res.stderr.strip()}")

    with open(full_path, "r", encoding="utf-8", errors="ignore") as f:
        lines = [l.rstrip("\r\n") for l in f]

    if not lines or lines[0].strip() != "#!/usr/bin/env sh":
        first = lines[0] if lines else "Arquivo vazio"
        issues.append(
            f"Shebang não-canônico: '{first}' (esperado: '#!/usr/bin/env sh')")

    content = "\n".join(lines)
    if "set -eu" not in content:
        issues.append("Modo defensivo ausente (esperado: 'set -eu')")

    for idx, line in enumerate(lines, 1):
        if re.search(r">\s*/dev/null(?!\")", line) or re.search(r"2>\s*/dev/null(?!\")", line):
            if not re.search(r"> [\"\x27]/dev/null[\"\x27]", line):
                issues.append(
                    f"L{idx}: Redirecionamento para /dev/null sem aspas: {line.strip()}")

        for m in re.finditer(r"\bchmod\s+([0-9a-zA-Z\+\-\=]+)", line):
            mode = m.group(1)
            if re.match(r"^[0-7]{3}$", mode):
                issues.append(
                    f"L{idx}: chmod com 3 dígitos '{mode}' (esperado octal de 4 dígitos)")
            elif re.match(r"^[\+\-][rwxXst]+$", mode) or re.match(r"^[ugoa]+[\+\-\=]", mode):
                issues.append(
                    f"L{idx}: chmod simbólico '{mode}' (esperado octal de 4 dígitos)")

    try:
        res_git = subprocess.run(["git", "ls-files", "-s", "--", rel_path],
                                 cwd=repo_root, capture_output=True, text=True)
        if res_git.returncode == 0 and res_git.stdout.strip():
            git_mode = res_git.stdout.split()[0]
            has_sb = bool(lines and lines[0].startswith("#!"))
            if has_sb and git_mode != "100755":
                if fix:
                    try:
                        subprocess.run(["git", "update-index", "--chmod=+x", rel_path],
                                       cwd=repo_root, capture_output=True)
                        res_git2 = subprocess.run(["git", "ls-files", "-s", "--", rel_path],
                                                 cwd=repo_root, capture_output=True, text=True)
                        if res_git2.returncode == 0 and res_git2.stdout.strip():
                            git_mode = res_git2.stdout.split()[0]
                    except Exception:
                        pass
                if git_mode != "100755":
                    issues.append(f"Modo Git Index não-executável: {git_mode} (esperado: 100755)")
    except Exception:
        pass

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
    parser = argparse.ArgumentParser(description="Auditor de Sintaxe POSIX e Diretrizes Shell")
    parser.add_argument("--fix", action="store_true", help="Corrige modo executável (100755) no Git Index")
    parser.add_argument("--root", default="", help="Diretório raiz do repositório (padrão: ../..)")
    args = parser.parse_args()

    default_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    repo_root = os.path.abspath(args.root) if args.root else default_root
    sh_files = []

    for root, dirs, files in os.walk(repo_root):
        dirs[:] = [d for d in dirs if d not in IGNORE_DIRS]
        for f in sorted(files):
            if f.endswith(".sh"):
                sh_files.append(os.path.join(root, f))

    print("=" * 80)
    print(f"AUDITORIA DE SINTAXE E PADRÕES POSIX ({len(sh_files)} scripts)")
    print("=" * 80)

    failed = 0
    for full_path in sh_files:
        rel_path, issues = check_script(full_path, repo_root, fix=args.fix)
        if issues:
            failed += 1
            print(f"\n❌ {rel_path}:")
            for iss in issues:
                print(f"   • {iss}")

    if failed > 0:
        print(
            f"\nFALHA: {failed} script(s) com violações de sintaxe ou diretrizes POSIX.")
        sys.exit(1)
    else:
        print(
            f"\nSUCESSO: 100% dos {len(sh_files)} scripts .sh estão em conformidade canônica!")
        sys.exit(0)


if __name__ == "__main__":
    main()
