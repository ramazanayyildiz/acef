#!/usr/bin/env python3
"""Narrow fake-green test scanner for changed test files in a slice diff.

Usage:
  test-authenticity.py --repo <path> --base <rev> --head <rev> [--strict | --warn-only]

Default mode is warn-only (exit 0 with WARN lines). Pass --strict to exit 1 on findings.
Exit 2 on usage or git errors. Stdlib only.
"""
import argparse
import bisect
import os
import re
import subprocess
import sys
from pathlib import Path

TEST_DIR_RE = re.compile(r"(?:^|/)(?:tests|test|__tests__|spec)/", re.IGNORECASE)
TEST_EXT_RE = re.compile(r"\.(?:php|js|jsx|ts|tsx|mjs|cjs|py|rb|go|rs)$", re.IGNORECASE)

HUNK_RE = re.compile(rb"^@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")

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
# "catch, return; otherwise fail": the code after the catch only runs when nothing was thrown.
FAIL_CALL_RE = re.compile(
    r"(?:(?:\$this|test\s*\(\s*\))\s*->\s*|(?:self|static|parent|[\\\w]*Assert)\s*::\s*|(?:assert|expect)\s*\.\s*)?fail\s*\("
    r"|expect\s*\.\s*unreachable\s*\("
    r"|throw\s+new\b"
)
HANDLER_HEAD_RE = re.compile(r"(?:catch\s*(?:\([^)]*\)\s*)?|(finally)\s*)\{")
# Blocks that run on into the code after them; any other word before a brace starts a function, a class or a switch.
OPEN_BLOCKS = {"if", "elseif", "else", "try", ""}
LOOPS = {"for", "foreach", "while", "do", "await"}
JUMP_RE = re.compile(r"\b(?:return|continue|break)\b")
CATCH_ALL_RE = re.compile(r"(?:^|[\s|\\(])(?:Throwable|Exception|Error)\b(?!\\)")
# PHPUnit's own assertion failure is a RuntimeException.
CATCHES_FAILURE_RE = re.compile(r"(?:^|[\s|\\(])(?:Throwable|Exception|Error|RuntimeException|AssertionFailedError)\b(?!\\)")
ASSERT_RE = re.compile(r"\b(?:assert\w*|expect\w*|fail)\s*\(|\b(?:assert|expect)\s*\.\s*\w+\s*\(")
FAILS_AGAIN_RE = re.compile(r"\bthrow\b|\bfail\s*\(")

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
    """Run git and return its output as bytes: a decoded diff loses line ends and names."""
    return subprocess.run(["git", "--literal-pathspecs", "-C", str(repo), *args], capture_output=True)


def decode(raw: bytes) -> str:
    return raw.decode("utf-8", errors="replace")


def verify_rev(repo: Path, rev: str) -> str:
    proc = git(repo, "rev-parse", "--verify", "--quiet", f"{rev}^{{commit}}")
    if proc.returncode != 0 or not proc.stdout.strip():
        die2(f"unknown revision '{rev}' in repo {repo}")
    return decode(proc.stdout).strip()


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


def changed_test_files(repo: Path, base: str, head: str) -> list:
    """Return (path at head, paths to diff) for every added, changed or renamed test file."""
    proc = git(repo, "diff", "--name-status", "-z", "-M", "--diff-filter=AMRT", base, head)
    if proc.returncode != 0:
        die2(f"git diff --name-status failed: {decode(proc.stderr).strip()}")
    fields = iter(os.fsdecode(proc.stdout).split("\0"))
    files = []
    for status in fields:
        if not status:
            continue
        old = next(fields)
        path = next(fields) if status[0] == "R" else old
        if not is_test_path(path):
            continue
        # A renamed test is compared with its old name, so only new lines count.
        # A file moved into the tests is new as a test, so every line counts.
        files.append((path, [old, path] if is_test_path(old) and old != path else [path]))
    return files


def is_test_path(path: str) -> bool:
    return bool(TEST_DIR_RE.search(path) and TEST_EXT_RE.search(path))


def added_line_numbers(repo: Path, base: str, head: str, paths: list) -> set:
    """Line numbers at head that the diff adds. The hunk header says how many lines belong to it."""
    proc = git(
        repo, "diff", "--text", "--no-ext-diff", "--no-textconv", "--no-color", "-M",
        "-U0", "--inter-hunk-context=0", base, head, "--", *paths
    )
    if proc.returncode != 0:
        die2(f"git diff failed for {paths[-1]}: {decode(proc.stderr).strip()}")
    added = set()
    cur = old_left = new_left = 0
    for line in proc.stdout.split(b"\n"):
        if old_left > 0 or new_left > 0:
            if line.startswith(b"+"):
                added.add(cur)
                cur += 1
                new_left -= 1
            elif line.startswith(b"-"):
                old_left -= 1
            # anything else is git's own "\ No newline at end of file"
            continue
        m = HUNK_RE.match(line)
        if m:
            old_left = int(m.group(1) or 1)
            cur = int(m.group(2))
            new_left = int(m.group(3) or 1)
    return added


def line_number_at(text: str, index: int) -> int:
    return text.count("\n", 0, index) + 1


def strip_comment_lines(text: str) -> str:
    return "\n".join(line for line in text.split("\n") if not is_comment_line(line))


def blank_strings_and_comments(text: str, php: bool) -> str:
    """Same text and offsets, with strings and comments replaced by spaces."""
    out = list(text)
    i, n = 0, len(text)
    while i < n:
        two = text[i : i + 2]
        if two == "//" or (php and text[i] == "#" and two != "#["):
            end = text.find("\n", i)
            end = n if end < 0 else end
        elif two == "/*":
            end = text.find("*/", i + 2)
            end = n if end < 0 else end + 2
        elif text[i] in "'\"`":
            end = i + 1
            while end < n and text[end] != text[i]:
                end += 2 if text[end] == "\\" else 1
            end = min(end + 1, n)
        else:
            i += 1
            continue
        for k in range(i, end):
            if out[k] != "\n":
                out[k] = " "
        i = end
    return "".join(out)


class Code:
    """A file with strings and comments blanked, and its { } blocks."""

    def __init__(self, text: str, php: bool):
        self.text = blank_strings_and_comments(text, php)
        self.php = php
        self.braces = [m.start() for m in re.finditer(r"[{}]", self.text)]
        self.pair = {}  # brace -> the brace at the other end of its block
        self.outer = {}  # brace -> the opening brace of the block around its block, or -1
        stack = []
        for index in self.braces:
            if self.text[index] == "}" and stack:
                opening = stack.pop()
                self.pair[opening], self.pair[index] = index, opening
            self.outer[index] = stack[-1] if stack else -1
            if self.text[index] == "{":
                stack.append(index)

    def block_around(self, pos: int) -> int:
        """The opening brace of the innermost block around pos, or -1."""
        k = bisect.bisect_left(self.braces, pos) - 1
        if k < 0:
            return -1
        return self.braces[k] if self.text[self.braces[k]] == "{" else self.outer[self.braces[k]]

    def skip_space(self, index: int) -> int:
        while index < len(self.text) and self.text[index].isspace():
            index += 1
        return index

    def skip_space_back(self, index: int) -> int:
        while index >= 0 and self.text[index].isspace():
            index -= 1
        return index

    def word_before(self, index: int) -> str:
        """The word that makes the code from index on what it is: "if", "try", ...; "" after a complete statement."""
        index = self.skip_space_back(index - 1)
        if index < 0 or self.text[index] in ";{}":
            return ""
        if self.text[index] == ")":
            depth = 0
            while index >= 0:
                depth += {")": 1, "(": -1}.get(self.text[index], 0)
                index -= 1
                if depth == 0:
                    break
            index = self.skip_space_back(index)
        return re.search(r"\w*$", self.text[max(index - 40, 0) : index + 1]).group(0) or "?"

    def handlers(self, pos: int):
        """Yield (is finally, head, body, end) for each catch or finally block that follows pos."""
        while True:
            m = HANDLER_HEAD_RE.match(self.text, self.skip_space(pos))
            close = self.pair.get(m.end() - 1, -1) if m else -1
            if close < 0:
                return
            pos = close + 1
            yield bool(m.group(1)), m.group(0), self.text[m.end() : close], pos

    def try_before(self, catch_start: int) -> int:
        """The opening brace of the try that the catch at catch_start belongs to, or -1."""
        end = self.skip_space_back(catch_start - 1)
        while end in self.pair and self.text[end] == "}":
            opening = self.pair[end]
            word = self.word_before(opening)
            if word != "catch":
                return opening if word == "try" else -1
            end = self.skip_space_back(self.text.rfind("catch", 0, opening) - 1)
        return -1


def failure_after(code: Code, pos: int, returns: bool) -> int:
    """Where the test fails if nothing was thrown: the first code that runs after the catch block ending at pos.

    Follows the code past further catch blocks and out of enclosing blocks. -1 when anything else comes first (a
    condition, another statement), at the end of the function, and when a catch that returns sits in a loop: the
    other rounds are then not checked.
    """
    while True:
        for is_finally, _, body, end in code.handlers(pos):
            if is_finally and JUMP_RE.search(body):
                return -1
            pos = end
        pos = code.skip_space(pos)
        if not code.text.startswith("}", pos):
            return pos if FAIL_CALL_RE.match(code.text, pos) else -1
        word = code.word_before(code.pair[pos]) if pos in code.pair else "?"
        if word not in OPEN_BLOCKS and (returns or word not in LOOPS):
            return -1
        pos += 1


def failure_is_swallowed(code: Code, pos: int) -> bool:
    """Does a try anywhere around the failure at pos catch it without failing again, or return over it in finally?"""
    opening = code.block_around(pos)
    while opening >= 0:
        if opening in code.pair and code.word_before(opening) == "try":
            for is_finally, head, body, _ in code.handlers(code.pair[opening] + 1):
                if is_finally and JUMP_RE.search(body):
                    return True
                if not is_finally and catches_failure(code, head) and not FAILS_AGAIN_RE.search(body):
                    return True
        opening = code.outer[opening]
    return False


def catches_failure(code: Code, head: str) -> bool:
    return not code.php or bool(CATCHES_FAILURE_RE.search(head))


def is_expected_failure(code: Code, m: re.Match) -> bool:
    """Is this catch the outcome the test expects, and does the test fail when nothing is thrown?

    Anything that could end the test green in another way means no: the try itself returns, or the catch takes an
    assertion failure of the test for the expected exception.
    """
    head, body = code.text[m.start() : m.start(1)], code.text[m.start(1) : m.end(1)]
    opening = code.try_before(m.start())
    if opening < 0:
        return False
    tried = code.text[opening + 1 : code.pair[opening]]
    if JUMP_RE.search(tried) or (catches_failure(code, head) and ASSERT_RE.search(tried)):
        return False
    if not ASSERT_RE.search(body) and not FAILS_AGAIN_RE.search(body) and (not code.php or CATCH_ALL_RE.search(head)):
        return False
    if code.word_before(code.text.rfind("try", 0, opening)) in LOOPS | {"if", "elseif", "else"}:  # without braces
        return False
    failure = failure_after(code, m.end(), bool(re.search(r"\breturn\b", body)))
    return failure >= 0 and not failure_is_swallowed(code, failure)


def scan_file(rel_path: str, text: str, added: set) -> list:
    findings = []
    if not added:
        return findings
    lines = text.split("\n")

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

    code = Code(text, php=rel_path.lower().endswith(".php"))
    for m in CATCH_BLOCK_RE.finditer(text):
        start_ln = line_number_at(text, m.start())
        end_ln = line_number_at(text, m.end())
        if not any(start_ln <= ln <= end_ln for ln in added):
            continue
        body_code = strip_comment_lines(m.group(1) or "")
        if SILENT_CATCH_STMT_RE.search(body_code) and not is_expected_failure(code, m):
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
    repo = Path(os.fsdecode(top.stdout).rstrip("\n"))  # git names files from the top, whatever --repo says

    base = verify_rev(repo, args.base)
    head = verify_rev(repo, args.head)

    changed_tests = changed_test_files(repo, base, head)

    if not changed_tests:
        print(f"SKIP: no changed test files in {base[:7]}..{head[:7]}")
        sys.exit(0)

    all_findings = []
    scanned = 0
    for rel_path, paths in changed_tests:
        added = added_line_numbers(repo, base, head, paths)
        if not added:
            continue
        scanned += 1
        blob = git(repo, "show", f"{head}:{rel_path}")
        if blob.returncode != 0:
            die2(f"git show {head}:{rel_path} failed: {decode(blob.stderr).strip()}")
        all_findings.extend(scan_file(rel_path, decode(blob.stdout), added))

    skipped = len(changed_tests) - scanned
    note = f"; {skipped} without added lines" if skipped else ""

    if not all_findings:
        print(f"PASS: {scanned} changed test file(s) scanned; no fake-green patterns found{note}")
        sys.exit(0)

    prefix = "FAIL" if args.strict else "WARN"
    for rel_path, ln, rule, msg in all_findings:
        print(f"{prefix}: {rel_path}:{ln} [{rule}] {msg}")
    if args.strict:
        print(f"FAIL: {len(all_findings)} fake-green test pattern(s) in {scanned} changed test file(s){note}")
        sys.exit(1)
    print(
        f"WARN: {len(all_findings)} fake-green test pattern(s) in {scanned} changed test file(s){note} "
        "(warn-only; pass --strict to block)"
    )
    sys.exit(0)


if __name__ == "__main__":
    main()
