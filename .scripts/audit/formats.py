#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Declarative Data & Config Formats Syntax Auditor
# ----------------------------------------------------------------
"""
Audit Formats: Valida integridade e sintaxe de formatos declarativos e scripts.
"""

import glob
import json
import os
import re
import shutil
import subprocess
import sys

try:
    import yaml
    HAS_YAML = True
except ImportError:
    HAS_YAML = False


def strip_jsonc(text):
    result = []
    in_string = False
    in_line_comment = False
    in_block_comment = False
    escape = False
    i = 0
    while i < len(text):
        c = text[i]
        nxt = text[i + 1] if i + 1 < len(text) else ""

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
            elif c == "\"":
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
        if c == "\"":
            in_string = True
            result.append(c)
            i += 1
            continue
        result.append(c)
        i += 1

    cleaned = "".join(result)
    return re.sub(r",\s*([\]}])", r"\1", cleaned)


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
    "Open Source",
    "OSS",
}


def main():
    repo_root = os.path.abspath(os.path.join(
        os.path.dirname(__file__), "../.."))
    errors = []
    scanned = 0
    for root, dirs, files in os.walk(repo_root):
        dirs[:] = [d for d in dirs if d not in IGNORE_DIRS]
        for f in files:
            if f.endswith(".json"):
                scanned += 1
                p = os.path.join(root, f)
                rel = os.path.relpath(p, repo_root)
                with open(p, "r", encoding="utf-8") as jf:
                    content = jf.read()
                try:
                    json.loads(strip_jsonc(content))
                except Exception as e:
                    errors.append(f"[JSON] {rel}: {e}")
            elif HAS_YAML and f.endswith((".yaml", ".yml")):
                scanned += 1
                p = os.path.join(root, f)
                rel = os.path.relpath(p, repo_root)
                with open(p, "r", encoding="utf-8") as yf:
                    try:
                        list(yaml.safe_load_all(yf))
                    except Exception as e:
                        errors.append(f"[YAML] {rel}: {e}")
            elif f.endswith(".reg"):
                scanned += 1
                p = os.path.join(root, f)
                rel = os.path.relpath(p, repo_root)
                with open(p, "r", encoding="utf-8", errors="ignore") as rf:
                    first = rf.readline().strip()
                    if not first.startswith("Windows Registry Editor Version 5.00"):
                        errors.append(f"[REG] {rel}: Cabeçalho inválido '{first}'")
            elif f.endswith(".ps1"):
                scanned += 1
                p = os.path.join(root, f)
                rel = os.path.relpath(p, repo_root)
                ps_bin = shutil.which("pwsh") or shutil.which("powershell")
                if ps_bin:
                    ps_script = (
                        "$t=$null; $e=$null; "
                        "[System.Management.Automation.Language.Parser]::ParseFile($env:AUDIT_PS1_PATH,[ref]$t,[ref]$e) | Out-Null; "
                        "if ($e -and $e.Count -gt 0) { $e | ForEach-Object { [Console]::Error.WriteLine($_.Message) }; exit 1 }"
                    )
                    ps_env = os.environ.copy()
                    ps_env["AUDIT_PS1_PATH"] = os.path.abspath(p)
                    res = subprocess.run([ps_bin, "-NoProfile", "-Command", ps_script], env=ps_env, capture_output=True, text=True)
                    if res.returncode != 0:
                        msg = (res.stderr or res.stdout or "PowerShell syntax error").strip().splitlines()[0]
                        errors.append(f"[PS1] {rel}: {msg}")
                else:
                    with open(p, "r", encoding="utf-8", errors="ignore") as pf:
                        content = pf.read()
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
