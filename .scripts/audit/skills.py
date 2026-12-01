#!/usr/bin/env python3
# template:sync
# ----------------------------------------------------------------
# Recipe: Canonical Portable AI Skills Budget & Integrity Auditor
# ----------------------------------------------------------------

import argparse
import os
import re
import sys


def scan_skills(skills_dir, min_lines=17, sweet_spot=128, max_lines=256):
    errors = []
    warnings = []
    clean_skills = []

    if not os.path.exists(skills_dir):
        return errors, warnings, clean_skills

    for entry in sorted(os.listdir(skills_dir)):
        skill_path = os.path.join(skills_dir, entry)
        if not os.path.isdir(skill_path):
            continue

        skill_md = os.path.join(skill_path, "SKILL.md")
        if not os.path.isfile(skill_md):
            errors.append((entry, "SKILL.md ausente no diretório"))
            continue

        with open(skill_md, "r", encoding="utf-8", errors="ignore") as f:
            lines = f.readlines()

        line_count = len(lines)
        content = "".join(lines)

        frontmatter_match = re.match(r"^---\n(.*?)\n---", content, re.DOTALL)
        if not frontmatter_match:
            errors.append((entry, "Frontmatter YAML delimitado por '---' ausente no topo"))
            continue

        fm_text = frontmatter_match.group(1)
        name_match = re.search(r"^name:\s*([^\s]+)", fm_text, re.MULTILINE)
        desc_match = re.search(r"^description:\s*(.+)", fm_text, re.MULTILINE)

        if not name_match:
            errors.append((entry, "Campo 'name' ausente no frontmatter"))
        else:
            declared_name = name_match.group(1).strip()
            if declared_name != entry:
                errors.append((entry, f"Nome no frontmatter '{declared_name}' diverge do diretório '{entry}'"))

        if not desc_match:
            errors.append((entry, "Campo 'description' ausente no frontmatter"))

        if line_count < min_lines:
            errors.append((entry, f"Abaixo do piso mínimo ({line_count} < {min_lines} linhas)"))
        elif line_count > max_lines:
            errors.append((entry, f"Monólito fatal: excede teto ({line_count} > {max_lines} linhas)"))
        elif line_count > sweet_spot:
            warnings.append((entry, line_count))
            clean_skills.append((entry, line_count))
        else:
            clean_skills.append((entry, line_count))

        code_blocks = re.findall(r"```(?:[a-zA-Z0-9_-]+)?\n(.*?)\n```", content, re.DOTALL)
        has_octal_code = any(("\\0" + "33") in block or ("\\0" + "01") in block for block in code_blocks)
        if has_octal_code:
            errors.append((entry, "Uso proibido de escapes octais (\\0" + "33 ou \\0" + "01) em bloco de código; utilize notação hexadecimal \\x1b ou [ -t 1 ] && echo -n $'\\e...'"))

    return errors, warnings, clean_skills


def main():
    parser = argparse.ArgumentParser(description="Auditor Canônico de Portable AI Skills")
    parser.add_argument("--min-lines", type=int, default=17, help="Piso mínimo de linhas (padrão: 17)")
    parser.add_argument("--sweet-spot", type=int, default=128, help="Teto do sweet spot (padrão: 128)")
    parser.add_argument("--max-lines", type=int, default=256, help="Teto rígido fatal (padrão: 256)")
    args = parser.parse_args()

    repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    skills_dirs = []
    for cand in ("agents/skills", ".agents/skills", "gemini", "skills"):
        target_candidate = os.path.join(repo_root, cand)
        if os.path.isdir(target_candidate):
            skills_dirs.append(target_candidate)

    if not skills_dirs:
        print("=" * 80)
        print("AUDITORIA DE SKILLS (Nenhum diretório de skills detectado)")
        print("=" * 80)
        print("\nSUCESSO: Repositório sem diretório de skills ([PASS]).")
        sys.exit(0)

    errors, warnings, clean_skills = [], [], []
    for skills_dir in skills_dirs:
        rel_dir = os.path.relpath(skills_dir, repo_root)
        d_errors, d_warnings, d_clean = scan_skills(
            skills_dir,
            min_lines=args.min_lines,
            sweet_spot=args.sweet_spot,
            max_lines=args.max_lines
        )
        errors.extend(d_errors)
        warnings.extend([(f"{rel_dir}/{name}/SKILL.md", count) for name, count in d_warnings])
        clean_skills.extend(d_clean)

    print("=" * 80)
    print(f"AUDITORIA DE SKILLS (Piso: {args.min_lines} | Sweet Spot: <= {args.sweet_spot} | Teto: <= {args.max_lines} linhas)")
    print(f"Total de skills auditadas: {len(clean_skills)}")
    print("=" * 80)

    if warnings:
        print(f"\n⚠️  {len(warnings)} SKILL(S) NA FAIXA DE DENSIDADE ({args.sweet_spot + 1} a {args.max_lines} linhas):")
        for rel_path, count in warnings:
            print(f"   {count:4d} linhas -> {rel_path}")

    if errors:
        print(f"\n❌ ERRO FATAL: {len(errors)} INCONFORMIDADE(S) ENCONTRADA(S):")
        for name, err_msg in errors:
            print(f"   • [{name}]: {err_msg}")
        sys.exit(1)
    else:
        print(f"\nSUCESSO: 100% das {len(clean_skills)} skills respeitam a anatomia canônica e o orçamento de linhas!")
        sys.exit(0)


if __name__ == "__main__":
    main()
