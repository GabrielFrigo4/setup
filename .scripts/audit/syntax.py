#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Shell Script POSIX & FreeBSD flua Syntax Auditor
# ----------------------------------------------------------------

import argparse
import os
import re
import shutil
import subprocess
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


def _check_git_executable(rel_path, repo_root, fix=False):
    """Ensure shebang entrypoints have mode 100755 in the Git index."""
    issues = []
    try:
        res_git = subprocess.run(["git", "ls-files", "-s", "--", rel_path],
                                 cwd=repo_root, capture_output=True, text=True,
                                 encoding="utf-8", errors="replace")
        if res_git.returncode == 0 and res_git.stdout.strip():
            git_mode = res_git.stdout.split()[0]
            if git_mode != "100755":
                if fix:
                    try:
                        subprocess.run(["git", "update-index", "--chmod=+x", rel_path],
                                       cwd=repo_root, capture_output=True)
                        res_git2 = subprocess.run(["git", "ls-files", "-s", "--", rel_path],
                                                  cwd=repo_root, capture_output=True, text=True,
                                                  encoding="utf-8", errors="replace")
                        if res_git2.returncode == 0 and res_git2.stdout.strip():
                            git_mode = res_git2.stdout.split()[0]
                    except Exception:
                        pass
                if git_mode != "100755":
                    issues.append(f"Modo Git Index não-executável: {git_mode} (esperado: 100755)")
    except Exception:
        pass
    return issues


def check_script(full_path, repo_root, fix=False):
    rel_path = os.path.relpath(full_path, repo_root)
    issues = []

    sh_bin = shutil.which("sh")
    if sh_bin:
        res = subprocess.run([sh_bin, "-n", full_path],
                             capture_output=True, text=True,
                             encoding="utf-8", errors="replace")
        if res.returncode != 0:
            issues.append(f"Sintaxe POSIX inválida: {res.stderr.strip()}")

    with open(full_path, "r", encoding="utf-8", errors="ignore") as f:
        lines = [l.rstrip("\r\n") for l in f]

    content = "\n".join(lines)
    parts = rel_path.replace("\\", "/").split("/")
    is_sourced_lib = (
        any(d in parts for d in ("core", "lib", "library"))
        and not (lines and lines[0].startswith("#!"))
    )
    is_dual_mode_loader = bool(re.search(r"_[a-z0-9_]*is_sourced\s*\(\)", content))

    if not is_sourced_lib:
        if not lines or lines[0].strip() != "#!/usr/bin/env sh":
            first = lines[0] if lines else "Arquivo vazio"
            issues.append(
                f"Shebang não-canônico: '{first}' (esperado: '#!/usr/bin/env sh')")

        if not is_dual_mode_loader and "set -eu" not in content:
            issues.append("Modo defensivo ausente (esperado: 'set -eu')")

    for idx, line in enumerate(lines, 1):
        if re.search(r"(?:[0-9]*>|&>)\s*/dev/null(?![\w/.-])", line):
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

    if lines and lines[0].startswith("#!"):
        issues.extend(_check_git_executable(rel_path, repo_root, fix=fix))

    return rel_path, issues


def _is_flua_script(full_path, rel_path):
    """Return True when a .lua file is a FreeBSD flua script or library module."""
    parts = rel_path.replace("\\", "/").split("/")
    if "_flua" in parts:
        return True
    try:
        with open(full_path, "r", encoding="utf-8", errors="ignore") as f:
            first = f.readline().strip()
        return first.startswith("#!/usr/libexec/flua")
    except OSError:
        return False


def check_flua_script(full_path, repo_root, fix=False, luac_bin=None):
    rel_path = os.path.relpath(full_path, repo_root)
    issues = []

    with open(full_path, "r", encoding="utf-8", errors="ignore") as f:
        lines = [l.rstrip("\r\n") for l in f]

    parts = rel_path.replace("\\", "/").split("/")
    is_lib = "_flua" in parts
    if not is_lib:
        if not lines or lines[0].strip() != "#!/usr/libexec/flua":
            first = lines[0] if lines else "Arquivo vazio"
            issues.append(
                f"Shebang flua não-canônico: '{first}' (esperado: '#!/usr/libexec/flua')")

    if luac_bin:
        res = subprocess.run([luac_bin, "-p", full_path],
                             capture_output=True, text=True,
                             encoding="utf-8", errors="replace")
        if res.returncode != 0:
            issues.append(f"Sintaxe Lua/flua inválida: {res.stderr.strip()}")

    if lines and lines[0].startswith("#!"):
        issues.extend(_check_git_executable(rel_path, repo_root, fix=fix))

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
    _configure_stdio()
    parser = argparse.ArgumentParser(description="Auditor de Sintaxe POSIX e FreeBSD flua")
    parser.add_argument("--fix", action="store_true", help="Corrige modo executável (100755) no Git Index")
    parser.add_argument("--root", default="", help="Diretório raiz do repositório (padrão: ../..)")
    args = parser.parse_args()

    default_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    repo_root = os.path.abspath(args.root) if args.root else default_root
    sh_files = []
    flua_files = []

    for root, dirs, files in os.walk(repo_root):
        dirs[:] = [d for d in dirs if d not in IGNORE_DIRS]
        for f in sorted(files):
            full = os.path.join(root, f)
            rel = os.path.relpath(full, repo_root)
            if f.endswith(".sh"):
                sh_files.append(full)
            elif f.endswith(".lua") and _is_flua_script(full, rel):
                flua_files.append(full)

    luac_bin = shutil.which("luac") or shutil.which("luac5.4")
    total = len(sh_files) + len(flua_files)
    print("=" * 80)
    print(f"AUDITORIA DE SINTAXE POSIX E FLUA ({len(sh_files)} .sh, {len(flua_files)} flua)")
    print("=" * 80)

    failed = 0
    for full_path in sh_files:
        rel_path, issues = check_script(full_path, repo_root, fix=args.fix)
        if issues:
            failed += 1
            print(f"\n❌ {rel_path}:")
            for iss in issues:
                print(f"   • {iss}")

    for full_path in flua_files:
        rel_path, issues = check_flua_script(
            full_path, repo_root, fix=args.fix, luac_bin=luac_bin)
        if issues:
            failed += 1
            print(f"\n❌ {rel_path}:")
            for iss in issues:
                print(f"   • {iss}")

    if failed > 0:
        print(
            f"\nFALHA: {failed} script(s) com violações de sintaxe ou diretrizes.")
        sys.exit(1)
    else:
        print(
            f"\nSUCESSO: 100% dos {total} scripts estão em conformidade canônica!")
        sys.exit(0)


if __name__ == "__main__":
    main()
