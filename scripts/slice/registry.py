#!/usr/bin/env python3
"""registry.py — lightweight slice pattern-registry & graduation checks.

  registry.py check-surface --repo <dir> --base <ref> [--head HEAD] --config <slice-method.json>
                            [--registry docs/ai/pattern-registry.json] [--slice <slice.md>] [--review <report.md>]...
      When base..head touches a UI path (routing.ui_paths unioned across base and head; docs/ and tests/ excluded):
        - verifies <repo>/<registry> exists, parses as JSON, and has list fields "patterns" and "doNotCopy";
        - requires at least one patterns[] entry listing "ui" in "surfaces" (case-insensitive), OR an explicit
          reviewer-confirmed risk acceptance ("Registry risk acceptance: <reason>" in --slice AND all verdict lines
          reading PASS + "Registry risk acceptance: confirmed — <reason>" in the current --review);
        - checks every doNotCopy[] entry carrying a non-empty "matchRegex" against ADDED lines only in the UI diff.
      Prints REGISTRY-SURFACE SKIP / PASS or FAIL: <reason> lines.

  registry.py check-graduation <file.md> [--repo <dir>] [--registry docs/ai/pattern-registry.json] [--require]
      When <file.md> has a "## Kapanış notu" heading (or --require is set):
        - requires a non-placeholder "Kalıp mezunu:" line outside fenced code;
        - accepts either "yok|none — <reason>" (reason >= 3 non-space chars, no placeholder) or one or more tokens
          (separated by ",", ";" or "·"): pattern:<id>, doNotCopy:<id>, check:<path>, rule:<path>;
        - verifies pattern/doNotCopy ids exist in <repo>/<registry> and check/rule paths are safe relative files on disk.
      Prints REGISTRY-GRADUATION SKIP / PASS or FAIL: <reason> lines.

Exit codes: 0 PASS/SKIP, 1 FAIL, 2 usage/config/unreadable input/invalid regex.
"""
import argparse
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import route  # noqa: E402,F401  (kept beside tour.py and route.py in ACEF & host slice kits)

FENCE_OPEN = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
VERDICT_LINE = re.compile(r"^\s*(?:[-*]\s+)?(?:Karar|Verdict)\s*:\s*(.*?)\s*$", re.I)
CLOSING_HEADING = re.compile(r"^ {0,3}##\s+Kapanış notu\b", re.I)
GRADUATION_LINE = re.compile(r"^\s*(?:[-*]\s+)?Kalıp mezunu\s*:\s*(.+?)\s*$", re.I)
RISK_LINE = re.compile(r"^\s*(?:[-*]\s+)?Registry risk acceptance\s*:\s*(.+?)\s*$", re.I)
RISK_CONFIRMED = re.compile(r"^confirmed\s*(?:—|–|--|-|:)\s*(.+)$", re.I)
NONE_WITH_REASON = re.compile(r"^(?:yok|none)\s*(?:—|–|--|-|:)\s*(.+)$", re.I)
NONE_BARE = re.compile(r"^(?:yok|none)\s*$", re.I)
TOKEN = re.compile(r"^(pattern|doNotCopy|check|rule):(\S+)$")
PLACEHOLDER = re.compile(r"<[^>]*>")
HUNK_NEW = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@")
TRAILING_HINT = re.compile(r"\s+\([^()]*registry\.py[^()]*\)\s*$")


def die(msg, code=2):
    print(f"registry.py: {msg}", file=sys.stderr)
    sys.exit(code)


def read_text(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.read()
    except (OSError, UnicodeDecodeError) as exc:
        die(f"cannot read {path}: {exc}")


def outside_fences(text):
    """Lines outside CommonMark fenced code blocks (mirrors tour.py)."""
    out, fence = [], None
    for line in text.splitlines():
        m = FENCE_OPEN.match(line)
        if fence is None:
            if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
                fence = m.group(1)
            else:
                out.append(line)
        elif m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and not m.group(2).strip():
            fence = None
    return out


def is_placeholder(value):
    v = (value or "").strip().strip("`").strip()
    if not v or v in ("-", "—", "–", "...", "…"):
        return True
    if "<" in v and ">" in v:
        return True
    return bool(PLACEHOLDER.search(v))


def meaningful_reason(reason):
    r = (reason or "").strip().strip("`").strip()
    if is_placeholder(r):
        return False
    return len(re.sub(r"\s+", "", r)) >= 3


def git(repo, *args, check=False):
    proc = subprocess.run(
        ["git", "-C", repo, *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if check and proc.returncode != 0:
        die(f"git {' '.join(args)} failed: {(proc.stderr or proc.stdout).strip()}")
    return proc


def resolve_commit(repo, ref, label):
    proc = git(repo, "rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}")
    sha = proc.stdout.strip()
    if proc.returncode != 0 or not sha:
        die(f"invalid {label} ref: {ref}")
    return sha


def load_ui_patterns_from_config_data(data, label, allow_missing=False):
    if not isinstance(data, dict):
        die(f"{label}: config must be a JSON object")
    routing = data.get("routing")
    if routing is None and allow_missing:
        return None
    if not isinstance(routing, dict):
        die(f"{label}: missing 'routing' object")
    if "ui_paths" not in routing and allow_missing:
        return None
    ui_paths = routing.get("ui_paths")
    if not isinstance(ui_paths, list):
        die(f"{label}: routing.ui_paths must be a list of regular expressions")
    compiled = []
    for raw in ui_paths:
        if not isinstance(raw, str) or not raw:
            die(f"{label}: routing.ui_paths entry must be a non-empty string, got {raw!r}")
        try:
            compiled.append((raw, re.compile(raw)))
        except re.error as exc:
            die(f"{label}: invalid regex in routing.ui_paths {raw!r}: {exc}")
    return compiled


def load_unioned_ui_paths(repo, base_sha, head_sha, config_path):
    """Load routing.ui_paths from head AND base git blobs (unioning regexes), or disk if absent on older refs."""
    abs_repo = os.path.realpath(repo)
    abs_cfg = os.path.realpath(config_path if os.path.isabs(config_path) else os.path.join(repo, config_path))
    rel_cfg = None
    if abs_cfg == abs_repo or abs_cfg.startswith(abs_repo + os.sep):
        rel_cfg = os.path.relpath(abs_cfg, abs_repo).replace(os.sep, "/")

    compiled_by_raw = {}
    found_ui_paths = False
    if rel_cfg:
        for label, sha in (("base", base_sha), ("head", head_sha)):
            proc = git(repo, "show", f"{sha}:{rel_cfg}")
            if proc.returncode == 0:
                try:
                    data = json.loads(proc.stdout)
                except ValueError as exc:
                    die(f"{label}:{rel_cfg}: invalid JSON: {exc}")
                loaded = load_ui_patterns_from_config_data(data, f"{label}:{rel_cfg}", allow_missing=True)
                if loaded is not None:
                    found_ui_paths = True
                    for raw, rx in loaded:
                        compiled_by_raw.setdefault(raw, rx)

    if not found_ui_paths:
        try:
            with open(abs_cfg, encoding="utf-8") as fh:
                data = json.load(fh)
        except (OSError, ValueError) as exc:
            die(f"cannot read config {config_path}: {exc}")
        for raw, rx in load_ui_patterns_from_config_data(data, config_path, allow_missing=False):
            compiled_by_raw.setdefault(raw, rx)

    return list(compiled_by_raw.values())


def touched_ui_files(repo, base_sha, head_sha, ui_regexes):
    proc = git(repo, "diff", "-z", "--no-renames", "--name-only", f"{base_sha}..{head_sha}", check=True)
    files = [p for p in proc.stdout.split("\0") if p]
    out = []
    for path in sorted(set(files)):
        if path.startswith("docs/") or path.startswith("tests/"):
            continue
        if any(rx.search(path) for rx in ui_regexes):
            out.append(path)
    return out


def load_registry(repo, registry_rel, exit_code_on_error=1):
    abs_repo = os.path.realpath(repo)
    reg_path = registry_rel if os.path.isabs(registry_rel) else os.path.join(abs_repo, registry_rel)
    if not os.path.isfile(reg_path):
        return None, f"pattern registry not found: {registry_rel}"
    try:
        with open(reg_path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError) as exc:
        return None, f"pattern registry unreadable ({registry_rel}): {exc}"
    if not isinstance(data, dict):
        return None, f"pattern registry must be a JSON object ({registry_rel})"
    if not isinstance(data.get("patterns"), list):
        return None, f"pattern registry 'patterns' must be a list ({registry_rel})"
    if not isinstance(data.get("doNotCopy"), list):
        return None, f"pattern registry 'doNotCopy' must be a list ({registry_rel})"
    return data, None


def reviews_for(slice_path):
    d = os.path.dirname(os.path.abspath(slice_path))
    if not os.path.isdir(d):
        return []
    stem = os.path.basename(slice_path)[:-3] if slice_path.endswith(".md") else os.path.basename(slice_path)
    found = []
    for name in os.listdir(d):
        m = re.fullmatch(re.escape(stem) + r"-review(?:-r(\d+))?\.md", name)
        if m:
            found.append((int(m.group(1) or 1), os.path.join(d, name)))
    return [p for _r, p in sorted(found)]


def last_match(lines, regex):
    val = None
    for line in lines:
        m = regex.match(line)
        if m:
            val = m.group(1).strip()
    return val


def has_confirmed_risk_acceptance(slice_path, review_paths):
    if not slice_path:
        return False, "no --slice provided"
    abs_slice = slice_path
    if not os.path.isfile(abs_slice):
        return False, f"slice file not found: {slice_path}"
    slice_lines = outside_fences(read_text(abs_slice))
    slice_reason = last_match(slice_lines, RISK_LINE)
    if not slice_reason or not meaningful_reason(slice_reason):
        return False, "missing or empty 'Registry risk acceptance:' in slice doc"

    rev_list = list(review_paths) if review_paths else reviews_for(abs_slice)
    if not rev_list:
        return False, "no review file found to confirm Registry risk acceptance"
    cur_review = rev_list[-1]
    if not os.path.isfile(cur_review):
        return False, f"review file not found: {cur_review}"
    rev_lines = outside_fences(read_text(cur_review))
    verdicts = []
    for line in rev_lines:
        m = VERDICT_LINE.match(line)
        if m:
            verdicts.append(m.group(1).strip().strip("`*").strip().upper())
    if not verdicts or any(v != "PASS" for v in verdicts):
        return False, f"current review verdict is not PASS ({verdicts or 'missing'})"
    rev_risk = last_match(rev_lines, RISK_LINE)
    if not rev_risk:
        return False, "missing 'Registry risk acceptance: confirmed — <reason>' in current review"
    cm = RISK_CONFIRMED.match(rev_risk)
    if not cm or not meaningful_reason(cm.group(1)):
        return False, f"invalid review risk acceptance line: {rev_risk!r}"
    return True, cm.group(1).strip()


def scan_donotcopy_added_lines(repo, base_sha, head_sha, ui_files, donotcopy_entries):
    rules = []
    for entry in donotcopy_entries:
        if not isinstance(entry, dict):
            continue
        raw_rx = entry.get("matchRegex")
        if not raw_rx:
            continue
        if not isinstance(raw_rx, str):
            die(f"doNotCopy '{entry.get('id', '?')}': matchRegex must be a string")
        try:
            rules.append((str(entry.get("id", "?")), str(entry.get("reason", "")), re.compile(raw_rx)))
        except re.error as exc:
            die(f"invalid matchRegex in doNotCopy '{entry.get('id', '?')}': {exc}")
    if not rules or not ui_files:
        return [], len(rules)

    proc = git(repo, "diff", "-U0", "--no-color", "--no-ext-diff", f"{base_sha}..{head_sha}", "--", *ui_files, check=True)
    failures = []
    cur_file = None
    lineno = 0
    for line in proc.stdout.splitlines():
        if line.startswith("+++ "):
            target = line[4:].strip()
            if target == "/dev/null":
                cur_file = None
            elif target.startswith("b/"):
                cur_file = target[2:]
            else:
                cur_file = target
            continue
        if line.startswith("@@ "):
            hm = HUNK_NEW.match(line)
            lineno = int(hm.group(1)) if hm else 0
            continue
        if cur_file and line.startswith("+") and not line.startswith("+++"):
            content = line[1:]
            for did, reason, rx in rules:
                if rx.search(content):
                    failures.append(f"doNotCopy '{did}' matched added line in {cur_file}:{lineno} ({reason})")
            lineno += 1
    return failures, len(rules)


def cmd_check_surface(args):
    repo = os.path.abspath(args.repo)
    if not os.path.isdir(repo):
        die(f"repo directory not found: {args.repo}")
    base_sha = resolve_commit(repo, args.base, "base")
    head_sha = resolve_commit(repo, args.head, "head")
    ui_regexes = load_unioned_ui_paths(repo, base_sha, head_sha, args.config)
    ui_files = touched_ui_files(repo, base_sha, head_sha, ui_regexes)
    if not ui_files:
        print("REGISTRY-SURFACE SKIP (no UI paths touched)")
        return 0

    data, err = load_registry(repo, args.registry)
    if err:
        print(f"FAIL: {err}")
        return 1

    status = str(data.get("status", "UNKNOWN"))
    ui_patterns = [
        p for p in data["patterns"]
        if isinstance(p, dict)
        and isinstance(p.get("surfaces"), list)
        and any(str(s).lower() == "ui" for s in p["surfaces"])
    ]
    failures = []
    if not ui_patterns:
        slice_path = args.slice
        if slice_path and not os.path.isabs(slice_path) and not os.path.isfile(slice_path):
            cand = os.path.join(repo, slice_path)
            if os.path.isfile(cand):
                slice_path = cand
        review_paths = []
        for rp in args.review or []:
            if not os.path.isabs(rp) and not os.path.isfile(rp):
                cand = os.path.join(repo, rp)
                review_paths.append(cand if os.path.isfile(cand) else rp)
            else:
                review_paths.append(rp)
        ok, why = has_confirmed_risk_acceptance(slice_path, review_paths)
        if not ok:
            failures.append(
                f"pattern registry (status={status}) has no 'ui' surface pattern "
                f"and no reviewer-confirmed Registry risk acceptance ({why})"
            )

    dnc_failures, dnc_checked = scan_donotcopy_added_lines(repo, base_sha, head_sha, ui_files, data["doNotCopy"])
    failures.extend(dnc_failures)

    if failures:
        prefix = "WARN" if args.warn_only else "FAIL"
        for f in failures:
            print(f"{prefix}: {f}")
        if args.warn_only:
            print(f"REGISTRY-SURFACE WARN ui_files={len(ui_files)} ui_patterns={len(ui_patterns)} doNotCopy={dnc_checked} findings={len(failures)}")
            return 0
        return 1

    print(f"REGISTRY-SURFACE PASS ui_files={len(ui_files)} ui_patterns={len(ui_patterns)} doNotCopy={dnc_checked}")
    return 0


def safe_relative_file_exists(repo, rel_path):
    if not rel_path or os.path.isabs(rel_path):
        return False, "path must be repo-relative"
    norm_parts = rel_path.replace("\\", "/").split("/")
    if ".." in norm_parts:
        return False, "path must not contain '..'"
    abs_repo = os.path.realpath(repo)
    abs_target = os.path.realpath(os.path.join(abs_repo, rel_path))
    if abs_target != abs_repo and not abs_target.startswith(abs_repo + os.sep):
        return False, "path escapes repository"
    if not os.path.isfile(abs_target):
        return False, f"file does not exist: {rel_path}"
    return True, None


def fail_or_warn(msg, warn_only):
    prefix = "WARN" if warn_only else "FAIL"
    print(f"{prefix}: {msg}")
    if warn_only:
        print("REGISTRY-GRADUATION WARN")
        return 0
    return 1


def cmd_check_graduation(args):
    file_path = args.file
    if not os.path.isfile(file_path):
        die(f"file not found: {file_path}")
    repo = os.path.abspath(args.repo)
    if not os.path.isdir(repo):
        die(f"repo directory not found: {args.repo}")

    lines = outside_fences(read_text(file_path))
    closing_idx = None
    for i, line in enumerate(lines):
        if CLOSING_HEADING.match(line):
            closing_idx = i
            break
    if closing_idx is None and not args.require:
        print("REGISTRY-GRADUATION SKIP (no closing note)")
        return 0

    scope = lines[closing_idx:] if closing_idx is not None else lines
    raw_value = last_match(scope, GRADUATION_LINE)
    if raw_value is None:
        return fail_or_warn("missing 'Kalıp mezunu:' line in closing note", args.warn_only)

    value = TRAILING_HINT.sub("", raw_value).strip()
    if is_placeholder(value):
        return fail_or_warn(f"'Kalıp mezunu:' value is empty or placeholder: {value!r}", args.warn_only)

    if NONE_BARE.match(value):
        return fail_or_warn("'Kalıp mezunu: yok' requires a concrete reason (e.g. 'yok — tekil veri düzeltmesi')", args.warn_only)

    nm = NONE_WITH_REASON.match(value)
    if nm:
        if not meaningful_reason(nm.group(1)):
            return fail_or_warn(f"'Kalıp mezunu:' reason is too short or placeholder: {nm.group(1)!r}", args.warn_only)
        print(f"REGISTRY-GRADUATION PASS ({value})")
        return 0

    tokens = [t.strip().strip("`").strip() for t in re.split(r"[,;·]", value)]
    tokens = [t for t in tokens if t]
    if not tokens:
        return fail_or_warn(f"'Kalıp mezunu:' has no valid tokens: {value!r}", args.warn_only)

    needs_registry = any(t.startswith(("pattern:", "doNotCopy:")) for t in tokens)
    pattern_ids = set()
    dnc_ids = set()
    if needs_registry:
        data, err = load_registry(repo, args.registry)
        if err:
            print(f"FAIL: {err}")
            return 1
        pattern_ids = {str(p.get("id")) for p in data["patterns"] if isinstance(p, dict) and p.get("id")}
        dnc_ids = {str(d.get("id")) for d in data["doNotCopy"] if isinstance(d, dict) and d.get("id")}

    failures = []
    for tok in tokens:
        tm = TOKEN.match(tok)
        if not tm:
            failures.append(f"invalid 'Kalıp mezunu:' token {tok!r} (expected pattern:<id>, doNotCopy:<id>, check:<path>, rule:<path>, or yok — <reason>)")
            continue
        kind, target = tm.group(1), tm.group(2)
        if kind == "pattern":
            if target not in pattern_ids:
                failures.append(f"pattern id not found in {args.registry}: {target}")
        elif kind == "doNotCopy":
            if target not in dnc_ids:
                failures.append(f"doNotCopy id not found in {args.registry}: {target}")
        else:
            ok, why = safe_relative_file_exists(repo, target)
            if not ok:
                failures.append(f"{kind}:{target} invalid ({why})")

    if failures:
        prefix = "WARN" if args.warn_only else "FAIL"
        for f in failures:
            print(f"{prefix}: {f}")
        if args.warn_only:
            print(f"REGISTRY-GRADUATION WARN findings={len(failures)}")
            return 0
        return 1

    print(f"REGISTRY-GRADUATION PASS ({value})")
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(prog="registry.py", description="Lightweight slice pattern-registry and graduation checks.")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_surf = sub.add_parser("check-surface", help="Check UI surface coverage and doNotCopy added lines.")
    p_surf.add_argument("--repo", required=True)
    p_surf.add_argument("--base", required=True)
    p_surf.add_argument("--head", default="HEAD")
    p_surf.add_argument("--config", required=True)
    p_surf.add_argument("--registry", default="docs/ai/pattern-registry.json")
    p_surf.add_argument("--slice", default="")
    p_surf.add_argument("--review", action="append", default=[])
    p_surf.add_argument("--warn-only", action="store_true")
    p_surf.set_defaults(func=cmd_check_surface)

    p_grad = sub.add_parser("check-graduation", help="Check closing-note 'Kalıp mezunu:' graduation line.")
    p_grad.add_argument("file")
    p_grad.add_argument("--repo", default=".")
    p_grad.add_argument("--registry", default="docs/ai/pattern-registry.json")
    p_grad.add_argument("--require", action="store_true")
    p_grad.add_argument("--warn-only", action="store_true")
    p_grad.set_defaults(func=cmd_check_graduation)

    try:
        args = ap.parse_args(argv)
    except SystemExit as exc:
        return exc.code if isinstance(exc.code, int) else 2
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
