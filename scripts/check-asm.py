#!/usr/bin/env python3
import re
import sys


def count_text(count, noun):
    return f'{count} {noun}' if count == 1 else f'{count} {noun}s'


paths = sys.argv[1:]
issues = 0
ASM_HEAD_RE = re.compile(r'\b(?:__asm__|asm)\b(?:\s+(?:__volatile__|volatile|inline|goto))*\s*\(')
STRING_RE = re.compile(r'"((?:\\.|[^"\\])*)"')

for path in paths:
    with open(path, encoding='utf-8-sig', errors='replace', newline='') as f:
        text = f.read()
    lines = text.split('\n')

    if path.endswith('.S'):
        for line_no, line in enumerate(lines, 1):
            if '\t' in line:
                print(f'{path}:{line_no}: tab character in .S file (use 4-space indentation)')
                issues += 1
            stripped = line.lstrip(' ')
            if stripped.startswith('#'):
                leading = len(line) - len(stripped)
                if leading != 0:
                    print(f'{path}:{line_no}: preprocessing directive # must sit at column 1')
                    issues += 1
        continue

    for match in ASM_HEAD_RE.finditer(text):
        start_idx = match.end() - 1
        depth = 0
        in_str = False
        escape = False
        end_idx = len(text)
        for idx in range(start_idx, len(text)):
            ch = text[idx]
            if in_str:
                if escape:
                    escape = False
                elif ch == '\\':
                    escape = True
                elif ch == '"':
                    in_str = False
            else:
                if ch == '"':
                    in_str = True
                elif ch == '(':
                    depth += 1
                elif ch == ')':
                    depth -= 1
                    if depth == 0:
                        end_idx = idx
                        break
        body = text[start_idx + 1 : end_idx]
        line_no = text.count('\n', 0, match.start()) + 1

        template_end = len(body)
        p_depth = 0
        in_s = False
        esc = False
        for idx, ch in enumerate(body):
            if in_s:
                if esc:
                    esc = False
                elif ch == '\\':
                    esc = True
                elif ch == '"':
                    in_s = False
            else:
                if ch == '"':
                    in_s = True
                elif ch == '(':
                    p_depth += 1
                elif ch == ')':
                    p_depth -= 1
                elif ch == ':' and p_depth == 0:
                    template_end = idx
                    break
        template = body[:template_end]
        literals = [m.group(1) for m in STRING_RE.finditer(template)]
        if not literals:
            continue
        for i, lit in enumerate(literals[:-1]):
            if not lit.endswith(r'\n\t'):
                position = f'{i + 1} of {len(literals)}'
                print(f'{path}:{line_no}: inline asm string {position} must end with \\n\\t')
                issues += 1
        if literals[-1].endswith(r'\n\t') or literals[-1].endswith(r'\n'):
            print(f'{path}:{line_no}: final inline asm string must not end with \\n or \\n\\t')
            issues += 1
        for i, lit in enumerate(literals):
            inner = lit[:-4] if lit.endswith(r'\n\t') else lit
            if ';' in inner or r'\n' in inner:
                print(
                    f'{path}:{line_no}: inline asm string {i + 1} packs multiple instructions; '
                    'write one per string'
                )
                issues += 1

files_text = count_text(len(paths), 'file')
if issues:
    issues_text = count_text(issues, 'issue')
    print(f'=> check-asm: {issues_text} in {files_text}')
    sys.exit(1)
else:
    print(f'=> check-asm: no inline or standalone assembly style issues in {files_text}')
