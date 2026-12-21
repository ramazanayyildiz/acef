#!/usr/bin/env python3
"""Narrow fake-green test scanner for changed test files in a slice diff.

Usage:
  test-authenticity.py --repo <path> --base <rev> --head <rev> [--strict | --warn-only]

Default mode is warn-only (exit 0 with WARN lines). Pass --strict to exit 1 on findings.
Exit 2 on usage or git errors. Stdlib only.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

TEST_DIR_RE = re.compile(r"(?:^|/)(?:tests|test|__tests__|spec)/", re.IGNORECASE)
TEST_EXT_RE = re.compile(r"\.(?:php|js|jsx|ts|tsx|mjs|cjs|py|rb|go|rs)$", re.IGNORECASE)

HUNK_RE = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@")

ADD_WARNING_RE = re.compile(r"\baddWarning\s*\(")
SELF_ASSERT_CALL_RE = re.compile(
    r"\b(?:assertSame|assertEquals|toEqual|toBe|equal|deepEqual|strictEqual)\s*\("
)
TAUTOLOGY_RES = (
    re.compile(r"\bassertTrue\s*\(\s*true\s*(?:,|\))"),
    re.compile(r"\bassertFalse\s*\(\s*false\s*(?:,|\))"),
    re.compile(r"\bexpect\s*\(\s*true\s*\)\s*(?:\.|->)\s*toBe\s*\(\s*true\s*\)"),
    re.compile(r"\bexpect\s*\(\s*false\s*\)\s*(?:\.|->)\s*toBe\s*\(\s*false\s*\)"),
)
CATCH_BLOCK_RE = re.compile(r"\bcatch\s*\([^)]*\)\s*\{([^{}]*)\}")
SILENT_CATCH_STMT_RE = re.compile(r"\b(?:continue|return)\s*;")

CHUNK_START_RE = re.compile(
    r"(?:^|\n)[ \t]*(?:(?:public|protected|private)\s+)?function\s+|(?:^|\n)[ \t]*(?:it|test)\s*\("
)
RUNTIME_NAME_RE = re.compile(
    r"(?<![A-Za-z0-9])(?:smoke|runtime|gate|real[-_ ]?path|entrypoint|admin[-_ ]?route|cms[-_ ]?runtime)(?![A-Za-z0-9])",
    re.IGNORECASE,
)
STATUS_ONLY_RE = re.compile(
    r"(?:->assert(?:Ok|Status\s*\(\s*200)|\bassertStatus\s*\(\s*200|\bassertOk\s*\()",
    re.IGNORECASE,
)
MEANINGFUL_ASSERT_RE = re.compile(
    r"(?:assertSee|assertDontSee|assertSeeText|assertJson|assertDatabase|assertRedirect"
    r"|assertHeader|assertDownload|assertFile|assertMissing|assertExists|assertQueued"
    r"|assertDispatched|assertSent|assertForbidden|assertUnauthorized|assertNotFound"
    r"|assertNoContent|assertSessionHasErrors|assertInvalid|assertValid|assertViewHas"
    r"|assertViewIs|assertLivewire|assertSet|assertSame|assertEquals|assertCount"
    r"|assertNotEmpty|expect\([^)]*\)(?:->|\.)(?:toContain|not(?:->|\.)toContain"
    r"|toMatch|toHave)|assertStringContains|assertMatchesRegularExpression)",
    re.IGNORECASE,
)


def die2(msg: str) -> None:
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(2)


def git(repo: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["git", "-C", str(repo), *args],
        capture_output=True,
        text=True,
        errors="replace",
    )


def verify_rev(repo: Path, rev: str) -> str:
    proc = git(repo, "rev-parse", "--verify", "--quiet", f"{rev}^{{commit}}")
    if proc.returncode != 0 or not proc.stdout.strip():
        die2(f"unknown revision '{rev}' in repo {repo}")
    return proc.stdout.strip()


def is_comment_line(line: str) -> bool:
    stripped = line.lstrip()
    return (
        stripped.startswith("//")
        or stripped.startswith("#")
        or stripped.startswith("*")
        or stripped.startswith("/*")
    )


def extract_balanced_paren(text: str, open_idx: int):
    """Return substring strictly inside balanced (...) starting at open_idx, or None."""
    quote = ""
    depth = 0
    for i in range(open_idx, len(text)):
        ch = text[i]
        prev = text[i - 1] if i > 0 else ""
        if quote:
            if ch == quote and prev != "\\":
                quote = ""
            continue
        if ch in ("'", '"', "`"):
            quote = ch
            continue
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return text[open_idx + 1 : i]
    return None


def split_top_level_args(args_text: str) -> list:
    args = []
    current = []
    quote = ""
    depth = 0
    for i, ch in enumerate(args_text):
        prev = args_text[i - 1] if i > 0 else ""
        if quote:
            current.append(ch)
            if ch == quote and prev != "\\":
                quote = ""
            continue
        if ch in ("'", '"', "`"):
            quote = ch
            current.append(ch)
            continue
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == "," and depth == 0:
            args.append("".join(current).strip())
            current = []
            continue
        current.append(ch)
    tail = "".join(current).strip()
    if tail:
        args.append(tail)
    return args


def has_self_assert(line: str) -> bool:
    for rx in TAUTOLOGY_RES:
        if rx.search(line):
            return True
    for m in SELF_ASSERT_CALL_RE.finditer(line):
        open_idx = m.end() - 1
        inner = extract_balanced_paren(line, open_idx)
        if inner is None:
            continue
        args = split_top_level_args(inner)
        if len(args) < 2:
            continue
        left = re.sub(r"\s+", " ", args[0]).strip()
        right = re.sub(r"\s+", " ", args[1]).strip()
        if left and left == right:
            return True
    return False


def added_line_numbers(repo: Path, base: str, head: str, rel_path: str) -> set:
    proc = git(repo, "diff", "-U0", base, head, "--", rel_path)
    if proc.returncode != 0:
        die2(f"git diff failed for {rel_path}: {proc.stderr.strip()}")
    added = set()
    cur = 0
    in_hunk = False
    for line in proc.stdout.splitlines():
        m = HUNK_RE.match(line)
        if m:
            cur = int(m.group(1))
            in_hunk = True
            continue
        if not in_hunk:
            continue
        if line.startswith("+++"):
            continue
        if line.startswith("+"):
            added.add(cur)
            cur += 1
        elif line.startswith("-"):
            continue
        else:
            cur += 1
    return added


def line_number_at(text: str, index: int) -> int:
    return text.count("\n", 0, index) + 1


def strip_comment_lines(text: str) -> str:
    return "\n".join(line for line in text.splitlines() if not is_comment_line(line))


def scan_file(rel_path: str, text: str, added: set) -> list:
    findings = []
    if not added:
        return findings
    lines = text.splitlines()

    for ln in sorted(added):
        if ln < 1 or ln > len(lines):
            continue
        line = lines[ln - 1]
        if is_comment_line(line):
            continue
        if ADD_WARNING_RE.search(line):
            findings.append(
                (rel_path, ln, "add-warning", "uses addWarning, which can turn a gate failure into a warning")
            )
        if has_self_assert(line):
            findings.append(
                (rel_path, ln, "self-assert", "self-referential or tautological assertion")
            )

    for m in CATCH_BLOCK_RE.finditer(text):
        start_ln = line_number_at(text, m.start())
        end_ln = line_number_at(text, m.end())
        if not any(start_ln <= ln <= end_ln for ln in added):
            continue
        body_code = strip_comment_lines(m.group(1) or "")
        if SILENT_CATCH_STMT_RE.search(body_code):
            findings.append(
                (
                    rel_path,
                    start_ln,
                    "silent-catch",
                    "catch block silently continues/returns; test must fail or explicitly skip with a blocker",
                )
            )

    starts = [m.start() for m in CHUNK_START_RE.finditer(text)]
    for idx, start_pos in enumerate(starts):
        end_pos = starts[idx + 1] if idx + 1 < len(starts) else len(text)
        chunk = text[start_pos:end_pos]
        # Skip leading newline matched by (?:^|\n)
        adj_start = start_pos + (1 if chunk.startswith("\n") else 0)
        start_ln = line_number_at(text, adj_start)
        end_ln = line_number_at(text, end_pos - 1 if end_pos > adj_start else adj_start)
        if not any(start_ln <= ln <= end_ln for ln in added):
            continue
        chunk_code = strip_comment_lines(chunk)
        if not RUNTIME_NAME_RE.search(chunk_code):
            continue
        if not STATUS_ONLY_RE.search(chunk_code):
            continue
        if MEANINGFUL_ASSERT_RE.search(chunk_code):
            continue
        findings.append(
            (
                rel_path,
                start_ln,
                "status-only-smoke",
                "runtime/smoke/gate test checks only HTTP/status without content, negative, DB, storage, queue, or dispatch proof",
            )
        )

    return findings


def main() -> None:
    parser = argparse.ArgumentParser(description="Narrow fake-green test scanner on changed test files.")
    parser.add_argument("--repo", required=True, help="Path to git repository")
    parser.add_argument("--base", required=True, help="Base git revision")
    parser.add_argument("--head", required=True, help="Head git revision")
    parser.add_argument("--strict", action="store_true", help="Exit 1 when findings are reported")
    parser.add_argument("--warn-only", action="store_true", help="Exit 0 with WARN lines (default)")
    args = parser.parse_args()

    if args.strict and args.warn_only:
        die2("cannot pass both --strict and --warn-only")

    repo = Path(args.repo).resolve()
    if not repo.is_dir():
        die2(f"repo path is not a directory: {repo}")
    top = git(repo, "rev-parse", "--show-toplevel")
    if top.returncode != 0:
        die2(f"not a git repository: {repo}")

    base = verify_rev(repo, args.base)
    head = verify_rev(repo, args.head)

    diff_names = git(repo, "diff", "--name-only", "--diff-filter=AM", base, head)
    if diff_names.returncode != 0:
        die2(f"git diff --name-only failed: {diff_names.stderr.strip()}")

    changed_tests = [
        p
        for p in diff_names.stdout.splitlines()
        if p and TEST_DIR_RE.search(p) and TEST_EXT_RE.search(p)
    ]

    if not changed_tests:
        print(f"SKIP: no changed test files in {base[:7]}..{head[:7]}")
        sys.exit(0)

    all_findings = []
    for rel_path in changed_tests:
        added = added_line_numbers(repo, base, head, rel_path)
        if not added:
            continue
        blob = git(repo, "show", f"{head}:{rel_path}")
        if blob.returncode != 0:
            die2(f"git show {head}:{rel_path} failed: {blob.stderr.strip()}")
        all_findings.extend(scan_file(rel_path, blob.stdout, added))

    if not all_findings:
        print(f"PASS: {len(changed_tests)} changed test file(s) scanned; no fake-green patterns found")
        sys.exit(0)

    prefix = "FAIL" if args.strict else "WARN"
    for rel_path, ln, rule, msg in all_findings:
        print(f"{prefix}: {rel_path}:{ln} [{rule}] {msg}")
    if args.strict:
        print(f"FAIL: {len(all_findings)} fake-green test pattern(s) in {len(changed_tests)} changed test file(s)")
        sys.exit(1)
    print(
        f"WARN: {len(all_findings)} fake-green test pattern(s) in {len(changed_tests)} changed test file(s) "
        "(warn-only; pass --strict to block)"
    )
    sys.exit(0)


if __name__ == "__main__":
    main()
