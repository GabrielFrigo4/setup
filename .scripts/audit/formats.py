#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Declarative Data & Config Formats Syntax Auditor
# ----------------------------------------------------------------
"""
Audit Formats: Valida integridade e sintaxe de formatos declarativos e scripts.
"""

import argparse
import json
import os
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


try:
    import yaml
    HAS_YAML = True
except ImportError:
    HAS_YAML = False
    if os.environ.get("CI") or os.environ.get("GITHUB_ACTIONS"):
        _configure_stdio()
        print("ERRO: PyYAML ausente em ambiente CI; auditoria YAML obrigatória.", file=sys.stderr)
        sys.exit(1)


def strip_jsonc(text):
    """Strip JSONC comments and trailing commas in a single lexer pass."""
    result = []
    in_string = False
    in_line_comment = False
    in_block_comment = False
    escape = False
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        nxt = text[i + 1] if i + 1 < n else ""

        if in_line_comment:
            if c == "\n":
                in_line_comment = False
                result.append(c)
            i += 1
            continue
        if in_block_comment:
            if c == "*" and nxt == "/":
                in_block_comment = False
                i += 2
                continue
            i += 1
            continue
        if in_string:
            result.append(c)
            if escape:
                escape = False
            elif c == "\\":
                escape = True
            elif c == '"':
                in_string = False
            i += 1
            continue
        if c == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if c == "/" and nxt == "*":
            in_block_comment = True
            i += 2
            continue
        if c == '"':
            in_string = True
            result.append(c)
            i += 1
            continue
        if c in ("]", "}"):
            j = len(result) - 1
            while j >= 0 and result[j] in (" ", "\t", "\r", "\n"):
                j -= 1
            if j >= 0 and result[j] == ",":
                result.pop(j)
        result.append(c)
        i += 1

    return "".join(result)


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


_JSONC_FILENAMES = {
    "settings.json",
    "keybindings.json",
    "extensions.json",
    "launch.json",
    "tasks.json",
    "jsconfig.json",
}


def _is_jsonc_path(rel_path):
    """Return True for ``.jsonc`` files and editor config JSONs that permit JSONC syntax."""
    norm = rel_path.replace("\\", "/").lower()
    base = os.path.basename(norm)
    return (
        norm.endswith(".jsonc")
        or base in _JSONC_FILENAMES
        or (base.startswith("tsconfig") and base.endswith(".json"))
        or "/.vscode/" in f"/{norm}"
        or "/snippets/" in f"/{norm}"
    )


def _read_reg_first_line(path):
    """Decode the first line of a Windows ``.reg`` file honoring UTF-16LE/UTF-8 BOM."""
    with open(path, "rb") as rf:
        raw = rf.read()
    if raw.startswith(b"\xff\xfe"):
        text = raw.decode("utf-16", errors="replace")
    elif raw.startswith(b"\xef\xbb\xbf"):
        text = raw.decode("utf-8-sig", errors="replace")
    else:
        text = raw.decode("utf-8", errors="replace")
    return text.splitlines()[0].strip() if text else ""


def main():
    """Audit declarative JSON, JSONC, YAML, REG, and PS1 files under the repository root."""
    _configure_stdio()
    parser = argparse.ArgumentParser(description="Auditor de formatos declarativos.")
    parser.add_argument("--root", default="", help="Diretório raiz do repositório (padrão: ../..).")
    args = parser.parse_args()
    default_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    repo_root = os.path.abspath(args.root) if args.root else default_root
    errors = []
    scanned = 0
    for root, dirs, files in os.walk(repo_root):
        dirs[:] = [d for d in dirs if d not in IGNORE_DIRS]
        for f in sorted(files):
            ext = os.path.splitext(f)[1].lower()
            p = os.path.join(root, f)
            rel = os.path.relpath(p, repo_root)
            if _is_jsonc_path(rel) and ext in (".json", ".jsonc"):
                scanned += 1
                try:
                    with open(p, "r", encoding="utf-8") as jf:
                        json.loads(strip_jsonc(jf.read()))
                except (OSError, UnicodeDecodeError, json.JSONDecodeError) as e:
                    errors.append(f"[JSONC] {rel}: {e}")
            elif ext == ".json":
                scanned += 1
                try:
                    with open(p, "r", encoding="utf-8") as jf:
                        json.loads(jf.read())
                except (OSError, UnicodeDecodeError, json.JSONDecodeError) as e:
                    errors.append(f"[JSON] {rel}: {e}")
            elif HAS_YAML and ext in (".yaml", ".yml"):
                scanned += 1
                try:
                    with open(p, "r", encoding="utf-8") as yf:
                        list(yaml.safe_load_all(yf))
                except (OSError, UnicodeDecodeError, yaml.YAMLError) as e:
                    errors.append(f"[YAML] {rel}: {e}")
            elif ext == ".reg":
                scanned += 1
                try:
                    first = _read_reg_first_line(p)
                except OSError as e:
                    errors.append(f"[REG] {rel}: {e}")
                    continue
                if not first.startswith("Windows Registry Editor Version 5.00"):
                    errors.append(f"[REG] {rel}: Cabeçalho inválido '{first}'")
            elif ext == ".ps1":
                scanned += 1
                try:
                    with open(p, "r", encoding="utf-8", errors="ignore") as pf:
                        content = pf.read()
                except OSError as e:
                    errors.append(f"[PS1] {rel}: {e}")
                    continue
                if content.count("{") != content.count("}"):
                    errors.append(f"[PS1] {rel}: Chaves não balanceadas")
                if content.count("(") != content.count(")"):
                    errors.append(f"[PS1] {rel}: Parênteses não balanceados")

    print("=" * 80)
    print(
        f"AUDITORIA DE FORMATOS DECLARATIVOS ({scanned} arquivos verificados)")
    print("=" * 80)

    if errors:
        print(f"\n❌ {len(errors)} ERRO(S) ENCONTRADO(S):")
        for err in errors:
            print(f"   • {err}")
        sys.exit(1)
    else:
        print(f"\nSUCESSO: 100% dos arquivos JSON, YAML, .reg e .ps1 são válidos!")
        sys.exit(0)


if __name__ == "__main__":
    main()
