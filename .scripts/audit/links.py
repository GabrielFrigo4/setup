#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Markdown Relative Documentation Links Integrity Auditor
# ----------------------------------------------------------------
"""
Audit Links: Valida integridade de links relativos em arquivos Markdown (.md).
"""

import argparse
import os
import re
import sys
import urllib.parse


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


_FENCE_OPEN_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
_SCHEME_SKIP_PREFIXES = ("http://", "https://", "mailto:", "tel:", "ftp:", "data:", "<http://", "<https://", "#")


def _configure_stdio():
    """Reconfigure stdout and stderr to UTF-8 with replacement when supported."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            try:
                reconfigure(encoding="utf-8", errors="replace")
            except (OSError, ValueError):
                pass


def _split_fences(content):
    """Separate Markdown prose from fenced code blocks supporting backticks and tildes."""
    prose_lines = []
    fenced_blocks = []
    in_fence = False
    fence_char = ""
    fence_len = 0
    current_block = []

    for line in content.split("\n"):
        if not in_fence:
            match = _FENCE_OPEN_RE.match(line)
            if match:
                marker = match.group(1)
                in_fence = True
                fence_char = marker[0]
                fence_len = len(marker)
                current_block = []
                continue
            prose_lines.append(line)
        else:
            stripped = line.lstrip(" ")
            if (
                len(line) - len(stripped) <= 3
                and stripped.startswith(fence_char * fence_len)
                and stripped.rstrip() == fence_char * len(stripped.rstrip())
            ):
                fenced_blocks.append("\n".join(current_block))
                in_fence = False
                fence_char = ""
                fence_len = 0
                current_block = []
            else:
                current_block.append(line)

    if in_fence and current_block:
        fenced_blocks.append("\n".join(current_block))

    return "\n".join(prose_lines), fenced_blocks


def _strip_link_title(raw_dest):
    """Extract the URL/path component from a Markdown link destination with optional title."""
    dest = raw_dest.strip()
    if not dest:
        return ""
    if dest.startswith("<"):
        end_idx = dest.find(">")
        if end_idx != -1:
            return dest[1:end_idx].strip()
    match = re.match(r'^(\S+)\s+(?:"[^"]*"|\'[^\']*\'|\([^)]*\))\s*$', dest)
    if match:
        return match.group(1)
    return dest


def _iter_markdown_links(text):
    """Yield ``(label, raw_destination)`` pairs supporting balanced parentheses in paths."""
    i = 0
    n = len(text)
    while i < n:
        if text[i] != "[":
            i += 1
            continue
        close_bracket = text.find("]", i + 1)
        if close_bracket == -1:
            break
        if close_bracket + 1 >= n or text[close_bracket + 1] != "(":
            i = close_bracket + 1
            continue
        label = text[i + 1:close_bracket]
        pos = close_bracket + 2
        depth = 1
        while pos < n and depth > 0:
            ch = text[pos]
            if ch == "\\":
                pos += 2
                continue
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    break
            pos += 1
        if depth == 0:
            yield label, text[close_bracket + 2:pos]
            i = pos + 1
        else:
            i = close_bracket + 2


def check_markdown_links(repo_root):
    md_files = []
    for root, dirs, files in os.walk(repo_root):
        dirs[:] = [d for d in dirs if d not in IGNORE_DIRS]
        for f in sorted(files):
            if f.endswith(".md"):
                md_files.append(os.path.join(root, f))

    broken = []
    total_links = 0

    for md_path in md_files:
        rel_md = os.path.relpath(md_path, repo_root)
        with open(md_path, "r", encoding="utf-8", errors="ignore") as f:
            content = f.read().replace("\r\n", "\n").replace("\r", "\n")

        prose, fenced_blocks = _split_fences(content)
        content_no_code = re.sub(r"(`+)(?!`)(.+?)(?<!`)\1", "CODE", prose)

        for block in fenced_blocks:
            for m in re.finditer(r"\[(https?://[^\]]+)\]\((https?://[^)]+)\)", block, re.IGNORECASE):
                total_links += 1
                broken.append((rel_md, m.group(1), m.group(2), "URL Markdown dentro de bloco de código"))

        for text, raw_dest in _iter_markdown_links(content_no_code):
            link = _strip_link_title(raw_dest)
            if not link or link.lower().startswith(_SCHEME_SKIP_PREFIXES):
                continue

            total_links += 1
            parts = link.split("#", 1)
            target = parts[0].strip()
            if not target:
                continue

            target_decoded = urllib.parse.unquote(target)
            if target_decoded.startswith("/"):
                resolved = os.path.normpath(os.path.join(repo_root, target_decoded.lstrip("/")))
            else:
                md_dir = os.path.dirname(md_path)
                resolved = os.path.normpath(os.path.join(md_dir, target_decoded))

            if not os.path.exists(resolved):
                broken.append((rel_md, text, link, resolved))

    return md_files, total_links, broken


def main():
    """Audit relative Markdown links under the repository root."""
    _configure_stdio()
    parser = argparse.ArgumentParser(description="Auditor de links relativos Markdown.")
    parser.add_argument("--root", default="", help="Diretório raiz do repositório (padrão: ../..).")
    args = parser.parse_args()
    default_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    repo_root = os.path.abspath(args.root) if args.root else default_root
    md_files, total_links, broken = check_markdown_links(repo_root)

    print("=" * 80)
    print(
        f"AUDITORIA DE LINKS MARKDOWN ({len(md_files)} arquivos .md | {total_links} links relativos)")
    print("=" * 80)

    if broken:
        print(f"\n❌ {len(broken)} LINK(S) QUEBRADO(S) ENCONTRADO(S):")
        for rel_md, text, link, resolved in broken:
            print(
                f"   • [{rel_md}] [{text}]({link}) -> não existe: {resolved}")
        sys.exit(1)
    else:
        print(
            f"\nSUCESSO: 100% dos {total_links} links relativos em {len(md_files)} documentos são válidos!")
        sys.exit(0)


if __name__ == "__main__":
    main()
