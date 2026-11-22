#!/usr/bin/env python3
"""Lint a drafted worklog entry (Markdown or Feishu XML) from stdin before publishing.

Usage:
    python3 lint_worklog.py [--allow-partial] <<'EOF'
    # 2026-11-22 WIP ...
    ...
    EOF

Exit code 0 on pass, 1 on any rule violation.
"""

from __future__ import annotations

import argparse
import re
import sys

REQUIRED_H2 = [
    "Motivation",
    "Recipe",
    "Conclusion",
    "Training dynamics",
    "References",
]

ENTRY_TITLE_RE = re.compile(r"^#\s+(?:\d{4}-\d{2}-\d{2}|未知)\s+(?:WIP|DONE)\s+\S+")
ABS_PATH_RE = re.compile(r"(?:/mnt/|/root/|/Users/|/data/)[^\s`'\")<>]+")
LONG_SHA_RE = re.compile(r"(?<![A-Za-z0-9_/-])[0-9a-f]{9,40}(?![A-Za-z0-9_/-])")
BARE_URL_RE = re.compile(r"https?://[^\s\)\"'>]+")
FUTURE_PLAN_RE = re.compile(
    r"(?:后续实验计划|未来计划|下一步计划|待执行方案|后续计划)"
)
KV_HEADER_RE = re.compile(r"(?:配置项|参数名?|字段|指标名|项目|属性|维度)")
SHORT_LINK_RE = re.compile(r"\b(?:dlc|tb|sb|git|eval)_link\b")
EXP_RUN_CONCAT_RE = re.compile(r"[A-Za-z0-9._-]{12,}/[A-Za-z0-9._-]{12,}")


def normalize_input(raw: str) -> str:
    """Convert basic Feishu XML tags to Markdown-like lines when XML is passed."""
    text = raw.strip()
    if not re.search(r"<(?:h1|h2|p|table|callout)\b", text):
        return raw
    # Flag callouts directly before stripping tags.
    text = re.sub(r"<callout\b[^>]*>", "\n__CALLOUT_VIOLATION__\n", text)
    text = re.sub(r"<h1\b[^>]*>(.*?)</h1>", r"\n# \1\n", text, flags=re.S)
    text = re.sub(r"<h2\b[^>]*>(.*?)</h2>", r"\n## \1\n", text, flags=re.S)
    text = re.sub(r"<h3\b[^>]*>(.*?)</h3>", r"\n### \1\n", text, flags=re.S)
    text = re.sub(
        r"<code\b[^>]*language=\"yaml\"[^>]*>(.*?)</code>",
        r"\n```yaml\n\1\n```\n",
        text,
        flags=re.S,
    )
    text = re.sub(r"<code\b[^>]*>(.*?)</code>", r"\n```\n\1\n```\n", text, flags=re.S)
    text = re.sub(r"<a\b[^>]*href=\"([^\"]+)\"[^>]*>(.*?)</a>", r"[\2](\1)", text, flags=re.S)

    def _table_to_md(match: re.Match[str]) -> str:
        tbl = match.group(0)
        rows = re.findall(r"<tr\b[^>]*>(.*?)</tr>", tbl, flags=re.S)
        md_rows: list[str] = []
        for idx, r in enumerate(rows):
            cells = re.findall(r"<t[hd]\b[^>]*>(.*?)</t[hd]>", r, flags=re.S)
            cleaned = [
                re.sub(r"<br\s*/?>", "<br/>", re.sub(r"<(?!br\s*/?>)[^>]+>", "", c)).strip().replace("\n", " ")
                for c in cells
            ]
            if not cleaned:
                continue
            md_rows.append("| " + " | ".join(cleaned) + " |")
            if idx == 0:
                md_rows.append("|" + "|".join(["-"] * len(cleaned)) + "|")
        return "\n" + "\n".join(md_rows) + "\n"

    text = re.sub(r"<table\b[^>]*>.*?</table>", _table_to_md, text, flags=re.S)
    text = re.sub(r"<(?:p|li)\b[^>]*>(.*?)</(?:p|li)>", r"\n\1\n", text, flags=re.S)
    text = re.sub(r"<(?!br\s*/?>)[^>]+>", "", text)
    return text


def strip_md_link_targets(line: str) -> str:
    return re.sub(r"\[([^\]]+)\]\([^\)]+\)", r"\1", line)


def is_numeric_cell(cell: str) -> bool:
    c = cell.strip()
    if not c or c in ("-", "—", "N/A", "未知"):
        return True
    return bool(re.match(r"^[+-]?\d[\d.,:%/×xXeE+-]*(?:\s*(?:s|ms|min|h|k|M|B|%|tokens?|题|步))?$", c))


def lint_text(raw: str, allow_partial: bool = False) -> list[str]:
    errors: list[str] = []
    if "<callout" in raw:
        errors.append("format: callout block is forbidden")
    if re.search(r'<img\b[^>]*\b(?:caption|alt)="[^"]+"', raw):
        errors.append("format: image description/caption is forbidden; omit --caption and explain in prose")
    for m in re.finditer(r"!\[([^\]]+)\]\([^\)]+\)", raw):
        if m.group(1).strip():
            errors.append(f"format: image description/alt text is forbidden ({m.group(1).strip()}); leave alt empty and explain in prose")

    text = normalize_input(raw)
    lines = text.splitlines()

    if "__CALLOUT_VIOLATION__" in text:
        if "format: callout block is forbidden" not in errors:
            errors.append("format: callout block is forbidden")

    in_code = False
    in_references = False
    h1_titles: list[tuple[int, str]] = []
    h2_titles: list[tuple[int, str]] = []
    table_blocks: list[tuple[int, list[str]]] = []
    cur_table_start: int | None = None
    cur_table: list[str] = []

    def flush_table() -> None:
        nonlocal cur_table_start, cur_table
        if cur_table_start is not None and cur_table:
            table_blocks.append((cur_table_start, cur_table))
        cur_table_start = None
        cur_table = []

    for idx, line in enumerate(lines, start=1):
        stripped = line.strip()
        if stripped.startswith("```"):
            flush_table()
            in_code = not in_code
            continue
        if in_code:
            continue

        if stripped.startswith("# ") and not stripped.startswith("## "):
            flush_table()
            h1_titles.append((idx, stripped))
            in_references = False
        elif stripped.startswith("## "):
            flush_table()
            sec = stripped[3:].strip()
            h2_titles.append((idx, sec))
            in_references = sec == "References"

        if stripped.startswith("|") and stripped.endswith("|"):
            if cur_table_start is None:
                cur_table_start = idx
            cur_table.append(stripped)
        else:
            flush_table()

        visible = strip_md_link_targets(line)

        if "·" in visible:
            errors.append(f"L{idx}: middot character '·' is forbidden in headings/prose/captions")
        if "原始" in visible:
            errors.append(f"L{idx}: word '原始' is forbidden")
        if FUTURE_PLAN_RE.search(visible):
            errors.append(f"L{idx}: future plans/proposals are forbidden ({FUTURE_PLAN_RE.search(visible).group(0)})")

        if not in_references:
            if ABS_PATH_RE.search(visible):
                errors.append(
                    f"L{idx}: absolute path in body/table ({ABS_PATH_RE.search(visible).group(0)}); move to Task setting or References yaml"
                )
            if BARE_URL_RE.search(visible):
                errors.append(
                    f"L{idx}: bare URL in body/table ({BARE_URL_RE.search(visible).group(0)}); use short link (<type>_link)"
                )
            for m in LONG_SHA_RE.finditer(visible):
                tok = m.group(0)
                if not tok.isdigit():
                    errors.append(
                        f"L{idx}: commit SHA/hash longer than 8 chars ({tok}); use 8-char short SHA"
                    )

    flush_table()

    # Heading and section checks for full entry mode
    if not allow_partial:
        entry_h1s = [(ln, t) for ln, t in h1_titles if t != "# Task setting"]
        if not entry_h1s:
            errors.append("structure: missing entry H1 '# YYYY-MM-DD [WIP|DONE] ...'")
        else:
            for ln, t in entry_h1s:
                if not ENTRY_TITLE_RE.match(t):
                    errors.append(
                        f"L{ln}: entry H1 must match '# YYYY-MM-DD (WIP|DONE) <purpose>', got: {t}"
                    )
        found_h2 = [sec for _, sec in h2_titles]
        missing_h2 = [req for req in REQUIRED_H2 if req not in found_h2]
        if missing_h2:
            errors.append(f"structure: missing required H2 section(s): {', '.join(missing_h2)}")
        else:
            positions = [found_h2.index(req) for req in REQUIRED_H2]
            if positions != sorted(positions):
                errors.append(
                    f"structure: H2 sections out of order; expected {' -> '.join(REQUIRED_H2)}"
                )

    # Table checks
    for start_ln, rows in table_blocks:
        parsed_rows = [
            [c.strip() for c in r.strip("|").split("|")]
            for r in rows
            if not re.match(r"^\|[\s:|-]+\|$", r)
        ]
        if not parsed_rows:
            continue
        header = parsed_rows[0]
        data_rows = parsed_rows[1:]
        ncols = len(header)

        if ncols == 2 and any(KV_HEADER_RE.search(h) for h in header):
            errors.append(f"L{start_ln}: 2-column key-value config table is forbidden ({header})")

        if len(data_rows) < 2 and len(data_rows) > 0:
            errors.append(
                f"L{start_ln}: table has only {len(data_rows)} data row; tables require >=2 items for side-by-side comparison"
            )

        numeric_cols = 0
        for col_idx in range(1, ncols):
            if data_rows and all(
                col_idx < len(r) and is_numeric_cell(strip_md_link_targets(r[col_idx]))
                for r in data_rows
            ):
                numeric_cols += 1
        is_numeric_table = ncols > 1 and numeric_cols >= max(1, ncols - 2)
        max_cols = 6 if is_numeric_table else 4
        if ncols > max_cols:
            errors.append(
                f"L{start_ln}: table has {ncols} columns (max {max_cols} for {'numeric' if is_numeric_table else 'comparison'} table)"
            )
        if len(data_rows) > 10:
            errors.append(
                f"L{start_ln}: table has {len(data_rows)} data rows (recommended <= 10)"
            )

        for r_off, row in enumerate(data_rows, start=2):
            for c_idx, cell in enumerate(row):
                vis = strip_md_link_targets(cell)
                if c_idx == 0 and "<br" not in cell and EXP_RUN_CONCAT_RE.search(vis):
                    errors.append(
                        f"L{start_ln + r_off}: single-line exp_name/run_name concatenation in col 1 ({vis}); split with <br/> or lift shared prefix"
                    )
                if len(SHORT_LINK_RE.findall(vis)) > 2:
                    errors.append(
                        f"L{start_ln + r_off}: entry cell has >2 short links ({vis})"
                    )
                if c_idx > 0 and len(vis) > 50 and not SHORT_LINK_RE.search(vis):
                    errors.append(
                        f"L{start_ln + r_off}: table cell col {c_idx + 1} exceeds 50 chars ({len(vis)} chars)"
                    )

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Lint drafted worklog Markdown/XML from stdin before Feishu publish."
    )
    parser.add_argument(
        "--allow-partial",
        action="store_true",
        help="Skip full-entry H1/H2 presence checks when linting a sub-section patch",
    )
    args = parser.parse_args()
    raw = sys.stdin.read()
    if not raw.strip():
        print("error: empty stdin", file=sys.stderr)
        return 2
    errors = lint_text(raw, allow_partial=args.allow_partial)
    if errors:
        print(f"FAIL ({len(errors)} issue(s)):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
