#!/usr/bin/env python3
"""route.py — size work from facts, not names (owner decision 2026-10-25; method/SLICE_LANE.md "Sizing from the diff").

  route.py card <intake-card.md> [--repo .] [--config <repo>/slice-method.json] [--profile <stack-profile.json>]
                [--log <jsonl>] [--work-id <ID>]
      Reads the six facts of templates/slice/intake-card.md and prints the route line:
      "Yol: native | HAFIF | TAM — <reason>". Exit 0.
      --work-id (R-4, 2026-11-08: claim before dispatch): a local or remote branch, or a worktree, whose name carries
      the id means another session already took the work: CLAIMED on stderr, exit 1 (stop and ask the owner). Open
      PRs are checked by the coordinator (gh pr list --search <ID>); the script stays offline.
      Invariant cards (2026-11-22): a card whose "Değişmez:" line says evet must carry the Envanter table, every row
      with a file:line; "evet, tarayıcı" (scanner/guard rule) also needs "Negatif korpus: <path>". Otherwise exit 2
      before the route line is printed or logged. A placeholder or empty flag is refused; no flag line is not checked.

  route.py check --base <ref> --declared native|HAFIF|TAM [--head HEAD] [--repo .] [--config <repo>/slice-method.json]
                 [--profile <stack-profile.json>] [--log <jsonl>]
      Classifies the actual diff with the same facts (path rules) and compares it with the declared route.
      Exit 0 OK, 0 with OVER_CEREMONY warning, 1 ROUTE_UP (the diff needs a heavier route), 2 usage/config error or a
      failed decision-log write (the verdict JSON is still printed; ROUTE_UP keeps exit 1).

  route.py scope --base <ref> --stage dev|integration [--head HEAD] [--repo .] [--config <repo>/slice-method.json]
                 [--profile <stack-profile.json>]
      The test scope the diff needs, for gate.sh; no declared route, no verdict. Exit 0 with one JSON line, 2 on error.

Host declaration (2026-12-02, retro review fable2 row 5): without --config the commands read <repo>/slice-method.json
(<repo> is --repo, default "."). If it is absent, "check" exits 2 before printing or logging anything: without it no host
or stack risk path loads, so "check" could never return ROUTE_UP (30 of one host's 39 gate scripts ran that way);
--profile alone is not a host declaration. "card" uses the file when it is there and otherwise runs as before (no new
stop at intake). A relative --profile still resolves against the working directory (or an explicit --config's
directory), not <repo>; a named --profile or --config that is not a file exits 2 in both commands (PR #40 review r1), the one new
stop for "card".

Routing table: any risk fact (money, permissions, personal data, schema/lock) -> TAM; no risk fact, reversible,
single surface and at most `native_max_files` files -> native; otherwise HAFIF. A docs-only diff is native.
Path rules ("routing.risk_paths", regular expressions per fact) come from the stack profile; slice-method.json "routing"
extends them (or replaces them per fact with "risk_paths_mode": "replace"). Size counts only files that are not docs
or "exclude_paths" (generated evidence); risk rules apply to code, not to "test_paths". Path rules are a floor, not
proof of safety: a reviewer still answers A7.

UI hint (2026-11-05, method/SLICE_LANE.md step 3b): "check" also prints "ui_candidate": "yes" with the changed code
files that match "routing.ui_paths" (a stack-neutral default; stacks and hosts extend it), else "unknown". It is a
hint for the slice tour decision, never a verified fact: the tour is triggered by changed user behaviour, which the
reviewer confirms; an unmatched diff is "unknown", not "no" (a backend change can alter a visible workflow).

Affected tests (affected_tests(), used by review-r2.py; 2026-11-03): "routing.test_map" is a list of
{"paths": <regex>, "tests": [<selector>, ...]}; a selector may use the regex groups (\\1, \\g<name>). A changed test
file is its own test; a code file matched by no entry is "unmapped" and adds "routing.test_map_fallback" (the wider
set), never fewer tests. Both lists extend the stack's in "extend" mode.

Test scope (owner decision 2026-12-26; TEST_SCOPE and STAGE_MAX below, pinned to method/control-dosing.json
"sliceTestScope"): "check" and "scope" print test_scope: docs (every changed path is a document) | affected | full (a risk
fact), with test_scope_reason, affected_tests and unmapped; "scope" adds stage_scope, the same after the stage's ceiling.
It runs more, never less, when the diff does not tell: full when an unmapped file meets no routing.test_map_fallback,
when no routing.risk_paths exist, and when nothing changed. It is also full when the diff changes a file that decides the
scope: the slice config, its stack profile, this script or the gate.sh next to it. Unlike the route it reads both sides
of a move, counts "exclude_paths" files, and lets a test_map entry win for a changed test file (a shared helper is no
test of its own). A deleted file keeps its map entry and the fallback; it is only never a selector itself, also
when an entry or the fallback names it.
affected_known is false when affected_tests cannot stand for the diff (nothing mapped, or an unmapped file without a
fallback that the diff leaves in place). A document is what routing.docs_paths says, except: dependency and build lists named .txt; a submodule entry;
and a file on a risk path that only its name or ending makes a document, outside a documents folder (src/pay/rates.txt).
An .md file stays a document, wherever it is.
"""
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone

RANK = {"native": 0, "HAFIF": 1, "TAM": 2}
FACTS = ["money", "permissions", "personal_data", "schema"]
SCOPES = ["docs", "affected", "full"]   # lighter to heavier
TEST_SCOPE = {"docs-only": "docs", "native": "affected", "HAFIF": "affected", "TAM": "full"}
STAGE_MAX = {"dev": "affected", "integration": "full"}   # developers and reviewers never owe a full suite
LISTS = re.compile(r"(^|/)((requirements|constraints)[^/]*|CMakeLists)\.txt$")   # named .txt, read by an installer or a build
DEFAULT_ROUTING = {
    "native_max_files": 3,
    "docs_paths": [r"(^|/)docs/", r"\.md$", r"\.txt$"],
    # tests count as tests: a risk word in a test file name is not a risk fact (stacks add their own test patterns)
    "test_paths": [r"(^|/)tests?/", r"(^|/)__tests__/", r"\.(test|spec)\.[A-Za-z]+$"],
    # never counted for size (generated evidence, lock files); docs paths are not counted either
    "exclude_paths": [],
    "risk_paths": {},
    # "extend" (default): host patterns add to the stack's; "replace": host patterns replace them per fact
    "risk_paths_mode": "extend",
    # changed file -> tests (affected_tests); an unmapped code file adds the fallback (wider) set
    "test_map": [],
    "test_map_fallback": [],
    # changed code files that hint at user-visible UI (ui_candidate); a hint, never a verified fact
    "ui_paths": [r"(^|/)(views?|templates?|components?|pages?|layouts?|screens?|widgets?)/",
                 r"\.(vue|svelte|jsx|tsx|html?|twig|hbs|css|scss)$"],
}


def die(msg, code=2):
    print(f"route.py: {msg}", file=sys.stderr)
    sys.exit(code)


def load_json(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except FileNotFoundError:
        return {}
    except json.JSONDecodeError as exc:
        die(f"invalid JSON in {path}: {exc}")


def profile_file(method, config_path, profile_path):
    """The stack profile's path, or None. A relative one resolves against the config's directory."""
    name = profile_path or method.get("stack_profile")
    return os.path.join(os.path.dirname(config_path) if config_path else ".", name) if name else None


def routing_config(config_path, profile_path):
    cfg = json.loads(json.dumps(DEFAULT_ROUTING))
    method = load_json(config_path) if config_path else {}
    profile = profile_file(method, config_path, profile_path)
    if profile:
        merge(cfg, load_json(profile).get("routing", {}))
    merge(cfg, method.get("routing", {}))
    for key in ("docs_paths", "test_paths", "exclude_paths", "ui_paths"):
        for pattern in cfg[key]:
            try:
                re.compile(pattern)
            except re.error as exc:
                die(f"bad pattern in routing.{key}: {pattern} ({exc})")
    for fact, patterns in cfg["risk_paths"].items():
        if fact not in FACTS:
            die(f"unknown fact in routing.risk_paths: {fact}")
        for pattern in patterns:
            try:
                re.compile(pattern)
            except re.error as exc:
                die(f"bad pattern for {fact}: {pattern} ({exc})")
    for entry in cfg["test_map"]:
        tests = entry.get("tests") if isinstance(entry, dict) else None
        if not isinstance(entry.get("paths") if isinstance(entry, dict) else None, str) or not isinstance(tests, list) \
                or not tests or not all(isinstance(t, str) and t for t in tests):
            die(f"routing.test_map entries need \"paths\" (regex) and a non-empty \"tests\" list: {entry!r}")
        try:
            re.compile(entry["paths"])
        except re.error as exc:
            die(f"bad pattern in routing.test_map: {entry['paths']} ({exc})")
    if not all(isinstance(t, str) and t for t in cfg["test_map_fallback"]):
        die("routing.test_map_fallback must be a list of non-empty strings")
    return cfg


def merge(target, source):
    mode = source.get("risk_paths_mode", target.get("risk_paths_mode", "extend"))
    if mode not in ("extend", "replace"):
        die(f"routing.risk_paths_mode must be extend or replace, got {mode!r}")
    for key, value in source.items():
        if key == "risk_paths":
            for fact, patterns in value.items():
                if mode == "extend":
                    target["risk_paths"][fact] = list(dict.fromkeys(target["risk_paths"].get(fact, []) + list(patterns)))
                else:
                    target["risk_paths"][fact] = list(patterns)
        elif key in ("test_paths", "exclude_paths", "docs_paths", "test_map_fallback", "ui_paths") and mode == "extend":
            target[key] = list(dict.fromkeys(target.get(key, []) + list(value)))
        elif key == "test_map" and mode == "extend":
            target[key] = target.get(key, []) + list(value)
        else:
            target[key] = value


def path_kinds(cfg):
    """(is_doc, is_test, is_excluded) predicates from the routing config."""
    def matcher(key):
        pats = [re.compile(p) for p in cfg[key]]
        return lambda f: any(p.search(f) for p in pats)
    return matcher("docs_paths"), matcher("test_paths"), matcher("exclude_paths")


def expand_groups(m, selector):
    """Only \\<n> and \\g<name> are expanded; every other backslash stays literal (namespaced test selectors)."""
    def group(g):
        try:
            return m.group(int(g.group(1)) if g.group(1) else g.group(2)) or ""
        except IndexError:
            die(f"routing.test_map selector {selector!r} names a group its pattern lacks: {g.group(0)}")
    return re.sub(r"\\(\d+)|\\g<(\w+)>", group, selector)


def usable_fallback(cfg, gone):
    """routing.test_map_fallback without the files that the diff deletes."""
    return [t for t in cfg["test_map_fallback"] if t not in gone]


def affected_tests(cfg, files, map_tests=False, gone=()):
    """Changed files -> (tests, mapping, unmapped). A test file is its own test (with map_tests: unless a
    routing.test_map entry matches it); docs and excluded paths need none; a code file matched by no routing.test_map
    entry is unmapped and adds routing.test_map_fallback (run more, never less). `gone`: the deleted ones among them; a
    deleted file is mapped like any other, but it is no selector, since no runner can run it. mapping: file -> tests it
    added. Order: first appearance."""
    is_doc, is_test, is_excluded = path_kinds(cfg)
    entries = [(re.compile(e["paths"]), e["tests"]) for e in cfg["test_map"]]
    tests, mapping, unmapped = [], {}, []

    def add(file, sel):
        mapping.setdefault(file, [])
        for t in sel:
            if t not in mapping[file]:
                mapping[file].append(t)
            if t not in tests:
                tests.append(t)

    for f in files:
        if is_doc(f) or is_excluded(f):
            continue
        if is_test(f) and f not in gone and not (map_tests and any(pat.search(f) for pat, _sel in entries)):
            add(f, [f])
            continue
        hit = False
        for pat, sel in entries:
            m = pat.search(f)
            # a selector that expands to nothing (an optional group that did not match), or to a deleted file, is no mapping
            tests_for = [t for t in (expand_groups(m, s) for s in sel) if t.strip() and t not in gone] if m else []
            if tests_for:
                hit = True
                add(f, tests_for)
        if not hit:
            unmapped.append(f)
    for f in unmapped:
        add(f, usable_fallback(cfg, gone))
    return tests, mapping, unmapped


def decide(facts, files, reversible, single_surface, native_max):
    hits = [f for f in FACTS if facts.get(f)]
    if hits:
        return "TAM", "risk fact: " + ", ".join(hits)
    if reversible and single_surface and files <= native_max:
        return "native", f"no risk fact, reversible single surface, {files} file(s)"
    return "HAFIF", f"no risk fact, {files} file(s)"


def log(path, entry):
    """Append to the decision log. Returns False (with a warning) on I/O failure; never raises."""
    if not path:
        return True
    entry = {"at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), **entry}
    try:
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        with open(path, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(entry, ensure_ascii=False) + "\n")
        return True
    except OSError as exc:
        print(f"route.py: LOG_FAILED could not write the decision log {path}: {exc}", file=sys.stderr)
        return False


# The slice's route line, copied into the review brief when it is filled; the "a | b | c" placeholder is not filled
YOL = re.compile(r"Yol:\**\s*(native|HAF[İI]F|TAM)\b\**\s*[—–-]\s*([^\s<*][^*\n]*)")


def yol_line(text):
    """The first filled 'Yol: <route> — <reason>' line, normalised, else None (review-r2.py brief)."""
    m = YOL.search(text)
    return f"Yol: {m.group(1).replace('HAFIF', 'HAFİF')} — {m.group(2).strip()}" if m else None


YES = re.compile(r"^\s*(evet|yes)\b", re.I)
NO = re.compile(r"^\s*(hay[ıi]r|no)\b", re.I)


def parse_card(path):
    rows = {}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            m = re.match(r"^\|\s*(G[1-6])\s*\|[^|]*\|([^|]*)\|", line)
            if m:
                rows[m.group(1)] = m.group(2).strip()
    missing = [g for g in ["G1", "G2", "G3", "G4", "G5", "G6"] if g not in rows]
    if missing:
        die(f"intake card is missing rows: {', '.join(missing)}")

    def yn(key):
        value = rows[key]
        if YES.match(value):
            return True
        if NO.match(value):
            return False
        die(f"{key} must start with evet/hayır (yes/no), got: {value!r}")

    count = re.search(r"\d+", rows["G1"])
    if not count:
        die("G1 must state an expected file count (a number)")
    facts = {"money": yn("G2"), "permissions": yn("G3"), "personal_data": yn("G4"), "schema": yn("G5")}
    return facts, int(count.group(0)), yn("G6")


# Invariant cards (owner decision 2026-11-22, digest 2026-W47 item 2): a card flagged "Değişmez: evet" lists every
# writer, path or input class with its file:line before the dev brief; a scanner/guard rule ("evet, tarayıcı") also
# names its negative corpus, committed in round 1. A card without the line is not checked (older cards).
FLAG = re.compile(r"^\W*De[gğ]i[sş]mez:\**\s*(.*)$", re.I | re.M)
CORPUS = re.compile(r"^\W*Negatif korpus:\**\s*(.*)$", re.I | re.M)
FILE_LINE = re.compile(r"[\w./-]+\.[A-Za-z0-9]+:\d+")
PLACEHOLDER = re.compile(r"<[^>]*>")


def invariant_problems(text):
    """'' when the card is fine, else why it is refused."""
    m = FLAG.search(text)
    if not m:
        return ""
    value = PLACEHOLDER.sub("", m.group(1)).strip(" `*")
    if NO.match(value):
        return ""
    if not YES.match(value):
        return "the 'Değişmez:' line is not filled: write 'evet', 'evet, tarayıcı' or 'hayır'"
    rows, inside = [], False
    for line in text.splitlines():
        if re.match(r"^\W*Envanter\b", line, re.I):
            inside = True
            continue
        if inside and line.startswith("|"):
            if re.match(r"^\|[\s:|-]+\|?\s*$", line) or re.search(r"Dosya:satır|file:line", line, re.I):
                continue   # separator or header
            rows.append(line)
        elif inside and rows and not line.strip().startswith("|"):
            break
    filled = [r for r in rows if FILE_LINE.search(PLACEHOLDER.sub("", r))]
    if not filled:
        return ("'Değişmez: evet' needs the Envanter table: one row per writer, path or input class, each with its "
                "file:line (placeholders do not count)")
    unfilled = [r for r in rows if r not in filled]
    if unfilled:
        return f"Envanter row without a file:line: {unfilled[0].strip()[:100]}"
    if re.search(r"taray[ıi]c[ıi]|scanner|guard|koruma", value, re.I):
        c = CORPUS.search(text)
        corpus = PLACEHOLDER.sub("", c.group(1)).strip(" `*") if c else ""
        if not corpus or re.match(r"(uygulanmaz|yok|n/?a)\b", corpus, re.I):
            return "a scanner/guard invariant needs 'Negatif korpus: <path>' (committed in round 1)"
    return ""


def claims(repo, work_id):
    """Branches (local and remote-tracking) and worktree paths whose name carries the work id, case-insensitively."""
    rx = re.compile(rf"(?<![A-Za-z0-9]){re.escape(work_id)}(?![0-9])", re.I)
    try:
        refs = subprocess.run(["git", "-C", repo, "for-each-ref", "--format=%(refname:short)", "refs/heads",
                               "refs/remotes"], check=True, capture_output=True, text=True).stdout.split()
        wts = subprocess.run(["git", "-C", repo, "worktree", "list", "--porcelain"], check=True, capture_output=True,
                             text=True).stdout.splitlines()
    except subprocess.CalledProcessError as exc:
        die(f"git failed while checking claims: {exc.stderr.strip()}")
    paths = [line.split(" ", 1)[1] for line in wts if line.startswith("worktree ")][1:]   # the main checkout is not a claim
    return [r for r in refs if rx.search(r)] + [p for p in paths if rx.search(os.path.basename(p))]


def host_config(args, required):
    """--config, else <repo>/slice-method.json. Absent: exit 2 when required ("check": without risk paths it cannot
    fail), else None ("card" runs on the defaults as before)."""
    if args.get("config"):
        if not os.path.isfile(args["config"]):
            die(f"--config {args['config']} is not a file: no host or stack risk path would load, so the route cannot be "
                "checked")
        return args["config"]
    repo = args.get("repo", ".")
    path = os.path.join(repo, "slice-method.json")
    if os.path.isfile(path):
        return path
    if required:
        die(f"no slice-method.json in {repo} and no --config: no risk path would load, so the route cannot be checked; "
            "run from the host root, or pass --repo <host root> or --config <file>")
    return None


def profile_arg(args):
    """--profile as before the default lookup (PR #40 review r1): a relative path resolves against the directory of an
    explicit --config, else against the cwd, never against the <repo> whose slice-method.json was found. A named profile
    that is not a file exits 2: load_json would read it as {} and no stack risk path would load."""
    profile = args.get("profile")
    if not profile:
        return None
    if os.path.isabs(profile):
        path = profile
    elif args.get("config"):
        path = os.path.join(os.path.dirname(args["config"]), profile)   # routing_config joins the same way
    else:
        path = os.path.join(os.getcwd(), profile)
    if not os.path.isfile(path):
        die(f"--profile {profile} is not a file ({path}): no stack risk path would load; a relative --profile resolves "
            "against the working directory, or the --config file's directory")
    return profile if args.get("config") else path


def cmd_card(args):
    if not args.get("card"):
        die("usage: route.py card <intake-card.md> [--repo .] [--config f] [--log f] [--work-id <ID>]")
    cfg = routing_config(host_config(args, required=False), profile_arg(args))
    facts, files, reversible = parse_card(args["card"])
    with open(args["card"], encoding="utf-8") as fh:
        problem = invariant_problems(fh.read())
    if problem:
        die(f"invariant card refused: {problem}")
    route, reason = decide(facts, files, reversible, reversible, cfg["native_max_files"])
    print(f"Yol: {route} — {reason}")
    logged = log(args.get("log"), {"kind": "card", "card": args["card"], "route": route, "reason": reason, "facts": facts, "files": files})
    taken = claims(args.get("repo", "."), args["work-id"]) if args.get("work-id") else []
    if taken:
        print(f"CLAIMED: {args['work-id']} already has {', '.join(taken[:5])}; another session took it — stop and ask "
              "the owner (R-4)", file=sys.stderr)
        return 1
    return 0 if logged else 2


def git_diff(repo, base, head, *options):
    """The NUL-separated fields of git diff (-z: git quotes a non-ASCII name otherwise, and no path rule matches it)."""
    try:
        out = subprocess.run(["git", "-C", repo, "diff", "-z", *options, f"{base}...{head}", "--"],
                             check=True, capture_output=True).stdout
    except subprocess.CalledProcessError as exc:
        die(f"git diff failed: {exc.stderr.decode(errors='replace').strip()}")
    return [os.fsdecode(name) for name in out.split(b"\0") if name]


def risk_evidence(cfg, files):
    """fact -> the first five of `files` that match its risk paths (facts without a match are left out)."""
    hits = {fact: [f for f in files if any(re.search(p, f) for p in cfg["risk_paths"].get(fact, []))] for fact in FACTS}
    return {fact: hit[:5] for fact, hit in hits.items() if hit}


def scope_files(repo, config_path, profile_path):
    """The files that decide the test scope, as a diff of `repo` names them: the slice config (the one that was read, and
    slice-method.json in the root), its stack profile, this script and the gate next to it. A file outside `repo` counts
    by its place in its own checkout, so tools started from another worktree of the host are recognised too."""
    def top(folder):   # "" outside a repository
        out = subprocess.run(["git", "-C", folder, "rev-parse", "--show-toplevel"], capture_output=True).stdout
        return os.fsdecode(out).rstrip("\n")

    names, root = {"slice-method.json"}, top(repo)
    for path in (config_path, profile_file(load_json(config_path), config_path, profile_path), __file__,
                 os.path.join(os.path.dirname(os.path.abspath(__file__)), "gate.sh")):
        for p in {path, os.path.realpath(path)} if path else ():
            folder = os.path.realpath(os.path.dirname(p) or ".")
            names |= {os.path.relpath(os.path.join(folder, os.path.basename(p)), t) for t in (root, top(folder)) if t}
    return names


def test_scope(cfg, repo, base, head, deciding):
    """The tests the diff needs (module docstring, "Test scope"). `deciding`: scope_files()."""
    # "ignore = all" in .gitmodules hides a submodule entry from a plain git diff
    raw = git_diff(repo, base, head, "--raw", "--no-renames", "--ignore-submodules=none")
    entries = dict(zip(raw[1::2], raw[::2]))   # path -> ":<old mode> <new mode> <old id> <new id> <status>"
    files = list(entries)
    gone = {f for f, entry in entries.items() if entry.endswith(" D")}
    is_doc, is_test, is_excluded = path_kinds(cfg)

    def document(f):
        if not is_doc(f) or LISTS.search(f) or "160000" in entries[f][1:].split()[:2]:   # 160000: a submodule entry
            return False
        # a documents folder: a docs pattern that needs more of the path than the bare file name
        in_folder = any(re.search(p, f) and not re.search(p, os.path.basename(f)) for p in cfg["docs_paths"])
        return in_folder or f.lower().endswith(".md") or not risk_evidence(cfg, [f])

    code = [f for f in files if not document(f)]
    everything = {**cfg, "docs_paths": [], "exclude_paths": []}   # `code` is sorted out already: each file counts
    tests, _mapping, unmapped = affected_tests(everything, code, map_tests=True, gone=gone)
    if any(re.search(r"[\x00-\x1f\x7f]", t) for t in tests):
        die("a changed file has a line break or another control character in its name; test selectors are one per line")
    known = bool(tests) and not (unmapped and not usable_fallback(cfg, gone))
    risks = risk_evidence(cfg, [f for f in code if not is_test(f) and not is_excluded(f)])
    route, reason = decide(risks, len(code), True, True, cfg["native_max_files"]) if code else \
        ("docs-only", "only documents changed")
    scope = TEST_SCOPE[route]
    own = next((f for f in files if any(d == f or d.startswith(f + "/") for d in deciding)), None)   # "/": in a submodule
    if not files:
        scope, reason = "full", "no changed file against the base"
    elif own:
        scope, reason = "full", f"the diff changes {ascii(own)}, which decides the test scope"
    elif code and scope != "full":
        if not any(cfg["risk_paths"].values()):
            scope, reason = "full", "no routing.risk_paths configured, so the risk cannot be judged"
        elif not known:
            scope = "full"
            reason = f"{len(unmapped)} changed file(s) without a routing.test_map entry, " + (
                "and every routing.test_map_fallback entry is deleted by the diff" if cfg["test_map_fallback"] else
                "no routing.test_map_fallback")
        else:   # decide() also says "reversible single surface"; nobody told the gate that
            reason = "no risk fact" + (f", {len(unmapped)} unmapped file(s) add routing.test_map_fallback" if unmapped else "")
    return {"changed": len(files), "test_scope": scope, "test_scope_reason": reason, "affected_tests": tests,
            "affected_known": known, "unmapped": unmapped}


def cmd_scope(args):
    stage = args.get("stage")
    if stage not in STAGE_MAX or not args.get("base"):
        die("usage: route.py scope --base <ref> --stage dev|integration [--head HEAD] [--repo .] [--config f]")
    repo, config, profile = args.get("repo", "."), host_config(args, required=True), profile_arg(args)
    result = test_scope(routing_config(config, profile), repo, args["base"], args.get("head", "HEAD"),
                        scope_files(repo, config, profile))
    result["stage_scope"] = min(result["test_scope"], STAGE_MAX[stage], key=SCOPES.index)
    print(json.dumps({"kind": "scope", "stage": stage, **result}))
    return 0


def cmd_check(args):
    declared = args.get("declared")
    if declared not in RANK or not args.get("base"):
        die("usage: route.py check --base <ref> --declared native|HAFIF|TAM [--head HEAD] [--repo .] [--config f]")
    repo, config, profile = args.get("repo", "."), host_config(args, required=True), profile_arg(args)
    cfg = routing_config(config, profile)
    files = git_diff(repo, args["base"], args.get("head", "HEAD"), "--name-only")
    def matcher(key):
        pats = [re.compile(p) for p in cfg[key]]
        return lambda f: any(p.search(f) for p in pats)

    is_doc, is_test, is_excluded = matcher("docs_paths"), matcher("test_paths"), matcher("exclude_paths")
    counted = [f for f in files if not is_doc(f) and not is_excluded(f)]
    code = [f for f in counted if not is_test(f)]
    ui_pats = [re.compile(p) for p in cfg["ui_paths"]]
    ui_hit = [f for f in code if any(p.search(f) for p in ui_pats)]
    evidence = risk_evidence(cfg, code)
    if not counted:
        required, reason = "native", "docs-only diff"
    else:
        required, reason = decide(evidence, len(counted), True, True, cfg["native_max_files"])
        if not code:
            reason += " (tests only)"
    if RANK[required] > RANK[declared]:
        verdict, code = "ROUTE_UP", 1
    elif RANK[declared] == RANK["TAM"] and required == "native":
        verdict, code = "OVER_CEREMONY", 0
    else:
        verdict, code = "OK", 0
    scope = test_scope(cfg, repo, args["base"], args.get("head", "HEAD"), scope_files(repo, config, profile))
    result = {"kind": "check", "declared": declared, "required": required, "verdict": verdict, "reason": reason,
              "files": len(files), "counted": len(counted), "evidence": evidence,
              "ui_candidate": "yes" if ui_hit else "unknown", "ui_paths": ui_hit[:10],
              **{k: scope[k] for k in ("test_scope", "test_scope_reason", "affected_tests", "unmapped")}}
    print(json.dumps(result, ensure_ascii=False))
    print(f"ui_candidate: {result['ui_candidate']}" + (f" ({', '.join(ui_hit[:10])})" if ui_hit else "")
          + " — hint only; the reviewer confirms user-visible behaviour change (SLICE_LANE step 3b)", file=sys.stderr)
    if verdict == "ROUTE_UP":
        print(f"ROUTE_UP: declared {declared}, the diff needs {required} ({reason}); stop and re-route", file=sys.stderr)
    elif verdict == "OVER_CEREMONY":
        print(f"OVER_CEREMONY: declared TAM for a {required} diff ({reason}); consider a lighter route next time",
              file=sys.stderr)
    # ROUTE_UP (1) always wins; otherwise a failed log write is an operational error (2), never a "stop" (1)
    if not log(args.get("log"), result) and code == 0:
        return 2
    return code


def parse(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        sys.exit(0)
    sub, rest, args = argv[0], argv[1:], {}
    i = 0
    while i < len(rest):
        a = rest[i]
        if a.startswith("--"):
            if i + 1 >= len(rest):
                die(f"{a} needs a value")
            args[a[2:]] = rest[i + 1]
            i += 2
        else:
            args["card"] = a
            i += 1
    return sub, args


def main():
    sub, args = parse(sys.argv[1:])
    if sub == "card":
        return cmd_card(args)
    if sub == "check":
        return cmd_check(args)
    if sub == "scope":
        return cmd_scope(args)
    die(f"unknown command: {sub} (card|check|scope)")


if __name__ == "__main__":
    sys.exit(main())
