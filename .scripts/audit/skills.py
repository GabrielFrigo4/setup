#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Canonical Portable AI Skills Budget & Integrity Auditor
# ----------------------------------------------------------------
"""Validate AI skills, rules, and AGENTS.md across a repository."""

import argparse
import os
import re
import sys

try:
    import yaml
except ImportError:
    yaml = None

OCTAL_TOKENS = ("\\0" + "33", "\\0" + "01")
TRIGGER_RE = re.compile(
    r"\b(ativ[ae]r?|use\s+(quando|para|ao|when|to)|usar\s+(ao|quando|para)|quando\s+o|when\s+)\b",
    re.IGNORECASE,
)
LATEX_PROSE_RE = re.compile(
    r"\$[^$\n]*(?:\\(?:rightarrow|leftarrow|leftrightarrow|le|ge|neq|times|approx|alpha|text|quad))[^$\n]*\$"
    r"|\$[A-Z_][A-Z0-9_]*\s*>",
)
CODE_FENCE_RE = re.compile(r"```(?:[a-zA-Z0-9_+-]+)?\n(.*?)\n```", re.DOTALL)
REQUIRED_RULE_KEYS = ("description", "globs", "always_on")


def _configure_stdio():
    """Reconfigure stdout and stderr to UTF-8 with replacement when supported."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            try:
                reconfigure(encoding="utf-8", errors="replace")
            except (OSError, ValueError):
                pass


def _parse_frontmatter_stdlib(fm_text):
    """Parse flat YAML frontmatter when PyYAML is unavailable.

    Args:
        fm_text: Raw frontmatter string between leading and closing delimiters.

    Returns:
        Tuple of (parsed_dict, error_message_or_none).
    """
    data = {}
    lines = fm_text.splitlines()
    idx = 0
    while idx < len(lines):
        raw = lines[idx]
        idx += 1
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        if raw[0].isspace():
            return None, f"Indentação inesperada na linha '{raw.strip()[:40]}'"
        if ":" not in raw:
            return None, f"Linha YAML sem separador ':' ('{raw.strip()[:40]}')"
        key, rest = raw.split(":", 1)
        key = key.strip()
        val = rest.strip()
        if not key or " " in key:
            return None, f"Chave YAML inválida '{key}'"
        if val in (">", ">-", "|", "|-"):
            folded = []
            while idx < len(lines) and (lines[idx].startswith(" ") or lines[idx].startswith("\t") or not lines[idx].strip()):
                folded.append(lines[idx].strip())
                idx += 1
            data[key] = " ".join(part for part in folded if part)
            continue
        if (val.startswith('"') and val.endswith('"') and len(val) >= 2) or (
            val.startswith("'") and val.endswith("'") and len(val) >= 2
        ):
            data[key] = val[1:-1]
            continue
        if ": " in val or val.endswith(":"):
            return None, f"Valor YAML sem aspas contém ':' em '{key}' (envolva em aspas duplas)"
        if val.lower() == "true":
            data[key] = True
        elif val.lower() == "false":
            data[key] = False
        else:
            data[key] = val
    return data, None


def parse_frontmatter(content):
    """Extract and parse leading YAML frontmatter from Markdown text.

    Args:
        content: Full UTF-8 text of a Markdown document.

    Returns:
        Tuple of (present_bool, parsed_dict_or_none, body_text, error_or_none).
    """
    content = content.replace("\r\n", "\n").replace("\r", "\n")
    match = re.match(r"^---\n(.*?)\n---(?:\n|$)(.*)$", content, re.DOTALL)
    if not match:
        return False, None, content, None
    fm_text, body = match.group(1), match.group(2)
    if yaml is not None:
        try:
            parsed = yaml.safe_load(fm_text)
        except Exception as exc:
            first_line = str(exc).splitlines()[0]
            return True, None, body, f"YAML inválido no frontmatter ({first_line})"
        if not isinstance(parsed, dict):
            return True, None, body, "Frontmatter YAML precisa ser um mapeamento chave: valor"
        return True, parsed, body, None
    parsed, err = _parse_frontmatter_stdlib(fm_text)
    return True, parsed, body, err


def has_octal_in_code(content):
    """Return True when any fenced code block contains forbidden octal escapes.

    Args:
        content: Markdown text to inspect.

    Returns:
        Boolean indicating presence of forbidden octal escape tokens.
    """
    content = content.replace("\r\n", "\n").replace("\r", "\n")
    for block in CODE_FENCE_RE.findall(content):
        if any(token in block for token in OCTAL_TOKENS):
            return True
    return False


def has_latex_in_prose(body):
    """Return True when prose outside code contains LaTeX arrow/math artifacts.

    Args:
        body: Markdown body with frontmatter already stripped.

    Returns:
        Boolean indicating whether LaTeX math noise appears in prose.
    """
    no_blocks = re.sub(r"```.*?```", "", body, flags=re.DOTALL)
    no_inline = re.sub(r"`[^`]*`", "", no_blocks)
    return bool(LATEX_PROSE_RE.search(no_inline))


def scan_skills(repo_root, skills_dir, cfg):
    """Audit every skill directory inside a skills root.

    Args:
        repo_root: Repository root used for human-readable relative paths.
        skills_dir: Directory containing skill subdirectories.
        cfg: Parsed argparse namespace with budget thresholds.

    Returns:
        Tuple of (errors, warnings, clean_count).
    """
    errors, warnings = [], []
    clean_count = 0
    if not os.path.isdir(skills_dir):
        return errors, warnings, clean_count

    rel_base = os.path.relpath(skills_dir, repo_root)
    is_gemini = os.path.basename(os.path.normpath(skills_dir)) == "gemini"

    for entry in sorted(os.listdir(skills_dir)):
        skill_path = os.path.join(skills_dir, entry)
        if not os.path.isdir(skill_path):
            continue
        label = f"{rel_base}/{entry}"
        skill_md = os.path.join(skill_path, "SKILL.md")
        if not os.path.isfile(skill_md):
            errors.append((label, "SKILL.md ausente no diretório"))
            continue

        with open(skill_md, "rb") as handle:
            raw = handle.read()
        byte_size = len(raw)
        content = raw.decode("utf-8", errors="replace").replace("\r\n", "\n").replace("\r", "\n")
        line_count = len(content.splitlines())

        present, fm, body, fm_err = parse_frontmatter(content)
        if not present:
            errors.append((label, "Frontmatter YAML delimitado por '---' ausente no topo"))
        elif fm_err:
            errors.append((label, fm_err))
        else:
            declared = fm.get("name")
            if not declared or not isinstance(declared, str):
                errors.append((label, "Campo 'name' ausente ou inválido no frontmatter"))
            elif declared.strip() != entry:
                errors.append((label, f"Nome '{declared.strip()}' diverge do diretório '{entry}'"))

            desc = fm.get("description")
            if not desc or not isinstance(desc, str) or not desc.strip():
                errors.append((label, "Campo 'description' ausente ou vazio no frontmatter"))
            else:
                desc_flat = " ".join(desc.split())
                if len(desc_flat) > cfg.desc_hard:
                    errors.append((label, f"description excede teto ({len(desc_flat)} > {cfg.desc_hard} chars)"))
                elif len(desc_flat) > cfg.desc_soft:
                    warnings.append((label, f"description acima da meta ({len(desc_flat)} > {cfg.desc_soft} chars)"))
                if not TRIGGER_RE.search(desc_flat):
                    warnings.append((label, "description sem verbo/condição Trigger-First"))

        if line_count < cfg.min_lines:
            errors.append((label, f"Abaixo do piso mínimo ({line_count} < {cfg.min_lines} linhas)"))
        elif line_count > cfg.max_lines:
            errors.append((label, f"Excede teto máximo de linhas ({line_count} > {cfg.max_lines})"))
        elif line_count > cfg.sweet_spot:
            warnings.append((label, f"Acima do sweet spot ({line_count} > {cfg.sweet_spot} linhas)"))

        if byte_size > cfg.max_bytes:
            warnings.append((label, f"SKILL.md acima da meta de bytes ({byte_size} > {cfg.max_bytes} B)"))

        if has_octal_in_code(content):
            errors.append((label, "Escape octal em bloco de código de SKILL.md; use \\x1b ou $'\\e'"))

        if has_latex_in_prose(body):
            warnings.append((label, "Notação LaTeX ou '$' solto na prosa de SKILL.md"))

        for dirpath, dirnames, filenames in os.walk(skill_path):
            dirnames.sort()
            for fname in sorted(filenames):
                full = os.path.join(dirpath, fname)
                sub_rel = os.path.relpath(full, skill_path).replace(os.sep, "/")
                if sub_rel == "SKILL.md":
                    continue
                top_part = sub_rel.split("/", 1)[0]
                if is_gemini and top_part != "assets" and not fname.endswith(".md"):
                    errors.append((label, f"Arquivo não-Markdown em skill Gemini: {sub_rel}"))
                if top_part == "references" and fname.endswith(".md"):
                    if sub_rel not in body and fname not in body:
                        warnings.append((label, f"Módulo órfão não citado em SKILL.md: {sub_rel}"))
                    with open(full, "r", encoding="utf-8", errors="replace") as ref_fp:
                        ref_text = ref_fp.read().replace("\r\n", "\n").replace("\r", "\n")
                    if has_octal_in_code(ref_text):
                        errors.append((label, f"Escape octal em bloco de código de {sub_rel}"))
                    if has_latex_in_prose(ref_text):
                        warnings.append((label, f"Notação LaTeX na prosa de {sub_rel}"))

        clean_count += 1

    return errors, warnings, clean_count


def scan_rules(repo_root, rules_dir, cfg):
    """Audit every Markdown rule file inside a rules directory.

    Args:
        repo_root: Repository root used for relative labels.
        rules_dir: Directory containing rule Markdown files.
        cfg: Parsed argparse namespace with budget thresholds.

    Returns:
        Tuple of (errors, warnings, count).
    """
    errors, warnings = [], []
    count = 0
    if not os.path.isdir(rules_dir):
        return errors, warnings, count

    for fname in sorted(os.listdir(rules_dir)):
        if not fname.endswith(".md") or fname == "README.md":
            continue
        full = os.path.join(rules_dir, fname)
        if not os.path.isfile(full):
            continue
        label = os.path.relpath(full, repo_root).replace(os.sep, "/")
        with open(full, "rb") as rule_fp:
            raw = rule_fp.read()
        content = raw.decode("utf-8", errors="replace").replace("\r\n", "\n").replace("\r", "\n")
        line_count = len(content.splitlines())
        present, fm, body, fm_err = parse_frontmatter(content)

        if not present:
            warnings.append((label, "Rule sem frontmatter YAML (description, globs, always_on)"))
        elif fm_err:
            errors.append((label, fm_err))
        else:
            missing = [k for k in REQUIRED_RULE_KEYS if k not in fm]
            if missing:
                warnings.append((label, f"Rule sem chaves obrigatórias no frontmatter: {', '.join(missing)}"))

        if line_count < cfg.min_lines:
            warnings.append((label, f"Rule abaixo do piso ({line_count} < {cfg.min_lines} linhas)"))
        elif line_count > cfg.sweet_spot:
            warnings.append((label, f"Rule acima do sweet spot ({line_count} > {cfg.sweet_spot} linhas)"))

        if len(raw) > cfg.max_bytes:
            warnings.append((label, f"Rule acima da meta de bytes ({len(raw)} > {cfg.max_bytes} B)"))

        if has_octal_in_code(content):
            errors.append((label, "Escape octal em bloco de código da rule"))
        if has_latex_in_prose(body):
            warnings.append((label, "Notação LaTeX ou '$' solto na prosa da rule"))
        count += 1

    return errors, warnings, count


def scan_agents_doc(repo_root, cfg):
    """Audit root AGENTS.md line and byte budgets when present.

    Args:
        repo_root: Repository root directory.
        cfg: Parsed argparse namespace with budget thresholds.

    Returns:
        Tuple of (errors, warnings, count).
    """
    errors, warnings = [], []
    agents_md = os.path.join(repo_root, "AGENTS.md")
    if not os.path.isfile(agents_md):
        return errors, warnings, 0
    with open(agents_md, "rb") as agents_fp:
        raw = agents_fp.read()
    content = raw.decode("utf-8", errors="replace").replace("\r\n", "\n").replace("\r", "\n")
    line_count = len(content.splitlines())
    if line_count > cfg.agents_max_lines:
        errors.append(("AGENTS.md", f"Acima do teto de governança ({line_count} > {cfg.agents_max_lines} linhas)"))
    if len(raw) > cfg.max_bytes:
        warnings.append(("AGENTS.md", f"Acima da meta de bytes ({len(raw)} > {cfg.max_bytes} B)"))
    if has_octal_in_code(content):
        errors.append(("AGENTS.md", "Escape octal em bloco de código"))
    return errors, warnings, 1


def main():
    """Run AI skills, rules, and AGENTS.md audit and exit non-zero on failure."""
    _configure_stdio()
    parser = argparse.ArgumentParser(description="Auditor Canônico de Portable AI Skills, Rules e AGENTS.md")
    parser.add_argument("--root", default="", help="Diretório raiz do repositório (padrão: ../..)")
    parser.add_argument("--min-lines", type=int, default=16, help="Piso mínimo de linhas (padrão: 16)")
    parser.add_argument("--sweet-spot", type=int, default=128, help="Teto do sweet spot (padrão: 128)")
    parser.add_argument("--max-lines", type=int, default=256, help="Teto máximo de linhas (padrão: 256)")
    parser.add_argument("--max-bytes", type=int, default=8192, help="Meta de bytes por núcleo (padrão: 8192)")
    parser.add_argument("--desc-soft", type=int, default=512, help="Meta de chars em description (padrão: 512)")
    parser.add_argument("--agents-max-lines", type=int, default=64, help="Teto rígido de linhas para AGENTS.md (padrão: 64)")
    parser.add_argument("--desc-hard", type=int, default=1024, help="Teto rígido de chars em description (padrão: 1024)")
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Mantido por compatibilidade (avisos já são fatais por padrão)",
    )
    parser.add_argument(
        "--warn-only",
        action="store_true",
        help="Exibe avisos sem falhar o código de saída (apenas diagnóstico local)",
    )
    args = parser.parse_args()

    repo_root = (
        os.path.abspath(args.root)
        if args.root
        else os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    )

    errors, warnings = [], []
    skill_count = 0
    rule_count = 0

    for cand in ("agents/skills", ".agents/skills", "gemini", "skills"):
        d_err, d_warn, d_cnt = scan_skills(repo_root, os.path.join(repo_root, cand), args)
        errors.extend(d_err)
        warnings.extend(d_warn)
        skill_count += d_cnt

    for cand in ("agents/rules", ".agents/rules"):
        r_err, r_warn, r_cnt = scan_rules(repo_root, os.path.join(repo_root, cand), args)
        errors.extend(r_err)
        warnings.extend(r_warn)
        rule_count += r_cnt

    a_err, a_warn, a_cnt = scan_agents_doc(repo_root, args)
    errors.extend(a_err)
    warnings.extend(a_warn)

    print("=" * 80)
    print(
        f"AUDITORIA DE SKILLS [{os.path.basename(repo_root)}] "
        f"(Skills: {skill_count} | Rules: {rule_count} | AGENTS.md: {a_cnt} | "
        f"Meta: {args.min_lines}-{args.sweet_spot}L, <= {args.max_bytes}B)"
    )
    print("=" * 80)

    if warnings:
        print(f"\n[AVISO] {len(warnings)} alerta(s) de conformidade:")
        for label, msg in warnings:
            print(f"  - [{label}]: {msg}")

    if errors:
        print(f"\n[ERRO] {len(errors)} inconformidade(s) encontrada(s):")
        for label, msg in errors:
            print(f"  - [{label}]: {msg}")
        sys.exit(1)

    if warnings and (args.strict or not args.warn_only):
        sys.exit(1)

    print("\nSUCESSO: Auditoria de skills, rules e AGENTS.md aprovada.")
    sys.exit(0)


if __name__ == "__main__":
    main()
