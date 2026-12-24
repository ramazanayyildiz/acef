#!/usr/bin/env python3
"""tour.py — the slice tour record check ("check", owner decision 2026-11-05; method/SLICE_LANE.md step 3b) and the stage
tour check before a promotion ("stage", owner decision 2026-12-23; step 3c).

  tour.py check <slice.md | closing-note.md> [--review <report.md>]... [--repo <dir>] [--config slice-method.json]
      Run before acceptance (the slice's "Tour:" line says "required — …" and the current review names the report)
      and again at closeout (the closing note's "Tour:" line names the report). The last "Tour:" line outside fenced
      code counts. Reviews default to <file>-review.md and <file>-review-r<n>.md next to the file, in round order;
      with --review (needed when the closing note is a separate file) the order given is the round order. The LAST
      review is the current round; only it can accept:
        - its verdict lines (Karar:/Verdict:, outside fences) all read exactly PASS;
        - it says "Tour report: <path>" (the same report the slice names) or "Tour exemption: confirmed — <reason>";
        - its "| T<n> | <disposition> | <blok> | <çözüm> |" rows give every finding's disposition. Earlier rounds'
          rows count only when it says "Tour dispositions: carried forward …"; the current row always wins, and a
          malformed current row never falls back to an earlier one.
      The checked tree is HEAD of --repo (no override). When HEAD is not the report's candidate, the change since the
      candidate must touch only docs/evidence paths (route.py routing.docs_paths/exclude_paths, slice-method.json
      evidence_dir; a note is printed), or a "Tour impact: <HEAD sha> — <why unaffected>" note in the current review or
      the checked file must name this HEAD (a note naming another sha is obsolete).
      FAIL also when: there is no Tour line; an exemption has no reason or names an unavailable environment (that is
      incomplete coverage); the report is missing or empty; a binding line is missing or a placeholder (Mode,
      Candidate + Base sha, Executor, Environment, Persona, Viewports, Off-happy-path, Coverage); a web tour lacks
      1280 or 390; coverage is not "complete"; there is no "Not reached" section; "FINDINGS: n" differs from the T<n>
      rows; a screenshot/trace a finding row names does not exist (report directory first, then the repo); a
      disposition row is malformed (disposition confirmed | needs_validation | rejected; blok evet | hayır | yes | no;
      çözüm açık | open | düzeltildi <sha> | fixed <sha> | backlog <id> | —); a blocking finding is neither rejected
      nor "düzeltildi|fixed <sha>".
      Exit 0 PASS, 1 FAIL (one "FAIL: <reason>" line each), 2 usage, config or unreadable file.

  tour.py stage <stage tour report.md> [--repo <dir>] [--config slice-method.json]
      Run before the integration branch goes to main and before a release, never as part of a slice gate. Exit codes as
      above; a FAIL stops the promotion. The case list is a file of its own, slice-method.json "stage_tour_cases" (path
      from the repo root, default --repo: the git tree of the current directory). It holds tables whose first column is
      "ID", one row per case, and no other line with a "|". In the report every table with the columns "ID" (first) and
      "Verdict" holds the verdicts; other tables do not count. A table is a header, a separator line with as many cells
      and the rows directly under it, each starting with "|"; any other line ends it. Fenced code, HTML comments and
      lines indented by four or more spaces do not count. FAIL when:
        - no case list is configured (also without slice-method.json), its file is missing or lists no case, a line with
          a "|" is in no ID table (an indented one too), a row has no id, or an id is there twice; the report is missing
          or is the case list itself;
        - there is not exactly one "Tour date: YYYY-MM-DD" line (the day of the OLDEST verdict in the report), it is not
          a real day, it lies in the future, or it is more than 7 days ago (STAGE_MAX_AGE_DAYS; no option changes it);
        - a listed case has no row or one outside a verdict table, a case has two rows, or a row's id is not listed;
        - a verdict is neither PASS nor FAIL P1..P4, alone in its cell, and names no "backlog <id>". That holds for
          CASE-WRONG and EXTERNAL too: both leave work for a person. The text next to the id is not judged. An id is
          letters, digits, "-", "_", "#" or "." with at least one digit, also as a Markdown link.
      It prints the number of listed cases and of rows per verdict.

Limits: "stage" reads the record. A FAIL P1 is a verdict: whether an open finding stops the promotion stays the
coordinator's ruling (step 3c). It cannot prove that the date is true, that the case list is complete, that a verdict
came from a real browser, that a backlog id exists, or that each tester had an own database.
"check": this checks the record's structure and bindings. It cannot prove that the exploration was genuine, that the
persona was the affected one, or that the reviewer's applicability judgement was right; the reviewer owns those.
A host that renders markdown files as UI narrows routing.docs_paths, or a .md change auto-passes the tree check.
"""
import datetime
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # route.py sits next to this file (ACEF and hosts)
import route  # noqa: E402

DISPOSITIONS = ("confirmed", "needs_validation", "rejected")
BLOCK = {"evet": True, "yes": True, "hayır": False, "hayir": False, "no": False}
BINDINGS = ("Mode", "Candidate", "Executor", "Environment", "Persona", "Viewports", "Off-happy-path", "Coverage")
FENCE_OPEN = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
TOUR_LINE = re.compile(r"^\s*(?:[-*]\s+)?Tour:\s*(.*?)\s*$")
FIELD = re.compile(r"^\s*(?:[-*]\s+)?([A-Za-z][A-Za-z -]*?):\s*(.*?)\s*$")
VERDICT_LINE = re.compile(r"^\s*(?:[-*]\s+)?(?:Karar|Verdict)\s*:\s*(.*?)\s*$", re.I)
SHA = re.compile(r"\b[0-9a-f]{7,40}\b")
FINDING_ROW = re.compile(r"^\s*\|\s*(T\d+)\s*\|")
ARTIFACT = re.compile(r"[\w./@-]+\.(?:png|jpe?g|webp|gif|svg|har|zip|webm|mp4|trace|json)\b", re.I)
ENV_REASON = re.compile(r"environment|unavailable|not available|no browser|ortam|kurulamad|erişilemed|çalışmıyor", re.I)
RESOLUTION = re.compile(r"^(?:(açık|open)\b|(düzeltildi|fixed)\b|backlog\s+\S|[—–-](?:\s|$))", re.I)
RESOLVED = re.compile(r"^(düzeltildi|fixed)\b.*\b[0-9a-f]{7,40}\b", re.I)
PLACEHOLDER = re.compile(r"<[^>]*>")
CARRY = re.compile(r"(?i)^carried forward\b")
STAGE_MAX_AGE_DAYS = 7
STAGE_VERDICTS = ("PASS", "FAIL", "CASE-WRONG", "EXTERNAL", "backlog")
STAGE_VERDICT = re.compile(r"(PASS)|(FAIL) P[1-4]|(?:(FAIL|CASE-WRONG|EXTERNAL)\b)?.*"
                           r"\bbacklog[ \t]+\[?(?=[\w#.-]*\d)[\w#.-]+(?=[\s\]),;:]|$).*", re.I)
TOUR_DATE = re.compile(r"^ {0,3}(?:[-*]\s+)?Tour date:\s*(.*?)\s*$")
# Comments and fences (rules of outside_fences) in one pass, whichever opens first; never closed: hides the rest
HIDDEN = re.compile(r"<!--.*?-->|^ {0,3}<!--(?!.*-->).*\Z"
                    r"|^ {0,3}(?P<fence>(?P<c>[`~])(?P=c){2,})(?!(?<=`)[^\n]*`)[^\n]*$"
                    r"(?:.*?^ {0,3}(?P=fence)(?P=c)*[ \t]*$\n?|.*\Z)", re.S | re.M)
TABLE_RULE = re.compile(r"^ {0,3}\|\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\s*$")


def die(msg, code=2):
    print(f"tour.py: {msg}", file=sys.stderr)
    sys.exit(code)


def read(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.read()
    except (OSError, UnicodeDecodeError) as exc:
        die(f"cannot read {path}: {exc}")


def outside_fences(text):
    """Lines outside fenced code, CommonMark rules (shared with metrics.py; same opener rule as review-r2.py fenced()):
    a fence opens with 3+ backticks or tildes (indent <= 3) — a backtick fence's info string may not contain a
    backtick; only the same character, at least as long, with nothing after it, closes it."""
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


def blank(value):
    """Empty, a dash, or an unfilled <placeholder>."""
    v = (value or "").strip().strip("`").strip()
    return not v or v in ("-", "—", "–") or bool(PLACEHOLDER.search(v))


def fields(lines):
    got = {}
    for line in lines:
        m = FIELD.match(line)
        if m and m.group(1) not in got:
            got[m.group(1)] = m.group(2)
    return got


def disposition_rows(lines):
    """T<n> -> (disposition, blocking, çözüm) or ("malformed", why, "") for every "| T<n> | … |" row; the last row of
    an id wins. Shared with metrics.py."""
    rows = {}
    for line in lines:
        if not FINDING_ROW.match(line):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        fid, rest = cells[0], [c.strip("` ").strip() for c in cells[1:]]
        if len(rest) < 3:
            rows[fid] = ("malformed", "needs | disposition | blok | çözüm |", "")
            continue
        disp, blok, res = rest[0].lower(), rest[1].lower(), rest[2]
        if disp not in DISPOSITIONS:
            rows[fid] = ("malformed", f"disposition {rest[0]!r} is not one of {' | '.join(DISPOSITIONS)}", "")
        elif blok not in BLOCK:
            rows[fid] = ("malformed", f"blok {rest[1]!r} is not evet | hayır", "")
        elif not res or PLACEHOLDER.search(res) or not RESOLUTION.match(res):
            rows[fid] = ("malformed", f"çözüm {res!r} is not açık | düzeltildi <sha> | backlog <id> | —", "")
        else:
            rows[fid] = (disp, BLOCK[blok], res)
    return rows


def current_dispositions(review_lines):
    """Dispositions the current (last) review accepts: its own rows, plus earlier rounds' rows only when it says
    "Tour dispositions: carried forward …". Shared with metrics.py."""
    if not review_lines:
        return {}
    cur = review_lines[-1]
    merged = {}
    if CARRY.match(fields(cur).get("Tour dispositions", "")):
        for lines in review_lines[:-1]:
            merged.update(disposition_rows(lines))
    merged.update(disposition_rows(cur))
    return merged


def path_value(value):
    v = value.split(" · ")[0].strip().strip("`").strip()
    return v if v and " " not in v and ("/" in v or v.endswith(".md")) else None


def reviews_for(slice_path):
    d, stem = os.path.dirname(os.path.abspath(slice_path)), os.path.basename(slice_path)[:-3]
    found = []
    for name in os.listdir(d):
        m = re.fullmatch(re.escape(stem) + r"-review(?:-r(\d+))?\.md", name)
        if m:
            found.append((int(m.group(1) or 1), os.path.join(d, name)))
    return [p for _r, p in sorted(found)]


def resolve(path, bases):
    if os.path.isabs(path):
        return path
    for base in bases:
        cand = os.path.join(base, path)
        if os.path.exists(cand):
            return cand
    return os.path.join(bases[0], path)


def git(repo, *args):
    try:
        return subprocess.run(["git", "-C", repo, *args], check=True, capture_output=True, text=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return None


def verdict_fails(lines):
    vals = [m.group(1).replace("*", "").strip().strip("`").strip() for m in map(VERDICT_LINE.match, lines) if m]
    if not vals:
        return ["the current review has no verdict line (Karar: **PASS**)"]
    bad = [v for v in vals if v.upper() not in ("PASS", "REVISE")]
    if bad:
        return [f"the current review's verdict is unreadable: {bad[0]!r}"]
    if len({v.upper() for v in vals}) > 1:
        return ["the current review's verdict lines disagree"]
    return [] if vals[0].upper() == "PASS" else [f"the current review's verdict is {vals[0].upper()}, not PASS"]


def tree_fails(repo, cand, impact, config, notes):
    head = git(repo, "rev-parse", "HEAD")
    if head is None:
        return [f"cannot resolve HEAD in {repo}"]
    if head.startswith(cand):
        return []
    full = git(repo, "rev-parse", "--verify", cand + "^{commit}")
    changed = git(repo, "diff", "--name-only", full, head) if full else None
    if changed is None:
        return [f"the report's candidate {cand} is not a commit in {repo}"]
    files = [f for f in changed.splitlines() if f.strip()]
    cfg = route.routing_config(config, None)
    is_doc, _is_test, is_excluded = route.path_kinds(cfg)
    method = route.load_json(config) if config else {}
    ev = method.get("evidence_dir") if isinstance(method.get("evidence_dir"), str) else None
    other = [f for f in files if not (is_doc(f) or is_excluded(f) or (ev and f.startswith(ev.rstrip("/") + "/")))]
    if not other:
        notes.append(f"candidate {cand[:12]} -> HEAD {head[:12]} changed only docs/evidence paths "
                     f"({len(files)} file(s), routing.docs_paths/exclude_paths/evidence_dir); no impact note needed")
        return []
    named = [n for n in impact if any(len(t) >= 7 and head.startswith(t) for t in SHA.findall(n))]
    if named:
        notes.append(f"candidate {cand[:12]} -> HEAD {head[:12]}; impact note: {named[-1]}")
        return []
    return [f"stale: the report's candidate {cand[:12]} is not HEAD {head[:12]} ({len(other)} non-docs file(s) "
            f"changed, e.g. {other[0]}); rerun the affected steps or add a Tour impact: <{head[:12]}> — <why> note"]


def check(args):
    target = args["file"]
    fails, notes = [], []
    own = outside_fences(read(target))
    tour = None
    for line in own:
        m = TOUR_LINE.match(line)
        if m:
            tour = m.group(1)
    review_paths = args["review"] or reviews_for(target)
    rv_lines = [outside_fences(read(p)) for p in review_paths]
    cur = fields(rv_lines[-1]) if rv_lines else {}
    if tour is None:
        return finish(target, ["no Tour line (slice or closing note: report path or not applicable: <reason>)"], [], "-")
    fails += verdict_fails(rv_lines[-1]) if rv_lines else ["no review report found (pass --review)"]
    value = tour.split(" · ")[0].strip()
    na = re.match(r"(?i)^(not applicable|uygulanmaz)\s*:?\s*(.*)$", value)
    if na:
        reason = na.group(2).strip()
        if blank(reason):
            fails.append("exemption without a reason")
        elif ENV_REASON.search(reason):
            fails.append("an unavailable environment is incomplete coverage, not an exemption")
        if not re.match(r"(?i)confirmed\b", cur.get("Tour exemption", "")):
            fails.append("exemption not confirmed by the current review (Tour exemption: confirmed — <reason>)")
        return finish(target, fails, notes, "exempt")

    named = path_value(value)
    in_review = path_value(cur.get("Tour report", "")) if not blank(cur.get("Tour report")) else None
    if not in_review:
        fails.append("the current review does not name the tour report (Tour report: <path>)")
    report = named or in_review
    if not report:
        return finish(target, fails + ["tour required but no report is named"], notes, "-")
    if named and in_review and os.path.normpath(in_review) != os.path.normpath(named):
        fails.append(f"the slice and the current review name different reports: {named} vs {in_review}")
    repo = args.get("repo") or git(os.path.dirname(os.path.abspath(target)), "rev-parse", "--show-toplevel") \
        or os.path.dirname(os.path.abspath(target))
    config = args.get("config") or (os.path.join(repo, "slice-method.json")
                                    if os.path.isfile(os.path.join(repo, "slice-method.json")) else None)
    bases = [repo, os.path.dirname(os.path.abspath(target)), os.getcwd()]
    if config:
        cfg = json.loads(read(config) or "{}")
        bases += [os.path.join(os.path.dirname(os.path.abspath(config)), cfg[k])
                  for k in ("evidence_dir", "slices_dir") if isinstance(cfg.get(k), str)]
    path = resolve(report, bases)
    if not os.path.isfile(path):
        return finish(target, fails + [f"report missing: {report}"], notes, report)
    text = read(path)
    if not text.strip():
        return finish(target, fails + [f"report empty: {report}"], notes, report)
    lines = outside_fences(text)
    got = fields(lines)
    for key in BINDINGS:
        if blank(got.get(key)):
            fails.append(f"report binding missing or a placeholder: {key}")
    if got.get("Mode") and got["Mode"].strip() not in ("slice", "outcome"):
        fails.append(f"Mode must be slice or outcome, got {got['Mode']!r}")
    shas = SHA.findall(got.get("Candidate", ""))
    if not blank(got.get("Candidate")) and len(shas) < 2:
        fails.append("Candidate line needs the candidate and base sha (Candidate: <sha> · Base: <sha>)")
    vp = got.get("Viewports", "")
    if not blank(vp) and not vp.lower().startswith("native") and not ("1280" in vp and "390" in vp):
        fails.append("a web tour needs both 1280 and 390 viewports")
    cov = got.get("Coverage", "")
    if not blank(cov) and not re.match(r"(?i)complete\b", cov):
        fails.append(f"coverage incomplete: {cov}")
    if not any(re.match(r"^\s*(#+\s*|\d+\.\s*(\*\*)?|[-*]\s*(\*\*)?)?Not reached", ln) for ln in lines):
        fails.append("no Not reached section")
    if shas:
        impact = [n for n in [cur.get("Tour impact", ""), fields(own).get("Tour impact", "")]
                  + re.findall(r"Tour impact:\s*(.+)$", tour) if not blank(n)]
        fails += tree_fails(repo, shas[0], impact, config, notes)
    findings = [m.group(1) for m in (FINDING_ROW.match(ln) for ln in lines) if m]
    count = got.get("FINDINGS", "").strip()
    if not re.fullmatch(r"\d+", count):
        fails.append("FINDINGS: <n> line missing")
    elif int(count) != len(findings):
        fails.append(f"FINDINGS: {count} but the findings table has {len(findings)} T<n> rows")
    rdir = os.path.dirname(os.path.abspath(path))
    for ln in lines:
        m = FINDING_ROW.match(ln)
        for art in ARTIFACT.findall(ln) if m else []:
            if not os.path.exists(resolve(art, [rdir, repo])):
                fails.append(f"{m.group(1)} evidence missing: {art}")
    disp = current_dispositions(rv_lines)
    for fid in dict.fromkeys(findings):
        if fid not in disp:
            fails.append(f"{fid} has no disposition in the current review round (earlier rounds count only after "
                         "'Tour dispositions: carried forward')")
            continue
        d, blocking, resolution = disp[fid]
        if d == "malformed":
            fails.append(f"{fid} disposition row malformed: {blocking}")
        elif blocking and d != "rejected" and not RESOLVED.match(resolution):
            fails.append(f"{fid} is an unresolved blocker ({d}, {resolution})")
    return finish(target, fails, notes, report)


def finish(target, fails, notes, report, label="TOUR-CHECK"):
    for n in notes:
        print(f"note: {n}")
    for f in fails:
        print(f"FAIL: {f}")
    print(f"{label} {'FAIL' if fails else 'PASS'} report={report} {target}")
    return 1 if fails else 0


def shown(text):
    """The lines outside fenced code and HTML comments, without a byte order mark."""
    return HIDDEN.sub("", text.lstrip("\ufeff")).split("\n")


def row_cells(line):
    row = re.sub(r"^\||(?<!\\)\|$", "", line.strip())
    return [re.sub(r"[*`]", "", c).strip() for c in re.split(r"(?<!\\)\|", row)]


def table_lines(lines):
    """(header, cells, line) of every line with a "|": header is None in no table, cells is None for a header, a
    separator or indented code. A table line starts with "|"; every other line ends the table."""
    head = None
    for line, following in zip(lines, lines[1:] + [""]):
        cells = row_cells(line)
        if re.match(r" {4}| {0,3}\t", line):  # indented code
            head = cells = None
        elif not re.match(r" {0,3}\|", line):
            head = None
        elif head is None and TABLE_RULE.match(following) and len(row_cells(following)) == len(cells):
            head, cells = [c.lower() for c in cells], None
        elif TABLE_RULE.match(line):
            cells = None
        if "|" in line:
            yield head, cells, line.strip()


def twice(ids):
    return [i for i in dict.fromkeys(ids) if ids.count(i) > 1]


def stage_cases(repo, config, report, fails):
    """The ids of the configured case list; an empty list (with its FAIL) when there is nothing to compare with."""
    if config or os.path.isfile(os.path.join(repo, "slice-method.json")):
        try:
            method = json.loads(read(config or os.path.join(repo, "slice-method.json")))
        except json.JSONDecodeError as exc:
            die(f"invalid JSON in {config or 'slice-method.json'}: {exc}")
        if not isinstance(method, dict):
            die(f"{config or 'slice-method.json'} must be a JSON object")
    else:
        method = {}
    listing = method.get("stage_tour_cases")
    if not isinstance(listing, str) or blank(listing):
        fails.append("no stage tour case list configured (slice-method.json stage_tour_cases: <path>)")
        return []
    path = os.path.join(repo, listing)
    if not os.path.isfile(path):
        fails.append(f"case list missing: {listing}")
        return []
    if os.path.exists(report) and os.path.samefile(path, report):
        fails.append("the case list is the report itself; keep the listed cases in a file of their own")
        return []
    table = [(head and head[0] == "id", cells, line) for head, cells, line in table_lines(shown(read(path)))]
    loose = [line for listed, _, line in table if not listed]
    ids = [cells[0] for listed, cells, _ in table if listed and cells]
    if loose:
        fails.append(f'case list has {len(loose)} line(s) with a "|" outside an ID table: '
                     + ", ".join(repr(line[:60]) for line in loose))
    elif not ids:
        fails.append(f"case list is empty: {listing} has no table row under a first column ID")
    if "" in ids:
        fails.append(f"case list has {ids.count('')} row(s) without an id: {listing}")
    ids = [i for i in ids if i]
    if twice(ids):
        fails.append(f"case list names an id twice: {', '.join(twice(ids))}")
    return list(dict.fromkeys(ids))


def stage_date_fails(values):
    if len(values) != 1:
        return [f"the report needs exactly one Tour date line, it has {len(values)}"]
    try:
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", values[0]):
            raise ValueError
        age = (datetime.date.today() - datetime.date.fromisoformat(values[0])).days
    except ValueError:
        return [f"Tour date is not a YYYY-MM-DD day: {values[0]!r}"]
    if age < 0:
        return [f"Tour date is in the future: {values[0]}"]
    if age > STAGE_MAX_AGE_DAYS:
        return [f"the tour is {age} days old ({values[0]}); a promotion needs one of at most {STAGE_MAX_AGE_DAYS} days"]
    return []


def stage(args):
    target = args["file"]
    repo = args.get("repo") or git(os.getcwd(), "rev-parse", "--show-toplevel") or os.getcwd()
    fails, notes = [], []
    cases = stage_cases(repo, args.get("config"), target, fails)
    if not os.path.isfile(target):
        return finish(repo, fails + [f"report missing: {target}"], notes, target, "STAGE-TOUR")
    lines = shown(read(target))
    fails += stage_date_fails([m.group(1) for m in map(TOUR_DATE.match, lines) if m])
    if not cases:  # nothing to compare the verdicts with; the reason is already a FAIL
        return finish(repo, fails, notes, target, "STAGE-TOUR")

    rows, loose = [], []
    for head, cells, _ in table_lines(lines):
        if cells and head and head[0] == "id" and "verdict" in head:
            rows.append((cells[0], (cells + [""] * len(head))[head.index("verdict")]))
        elif cells and not head and cells[0] in cases:  # cut off from its table: may contradict a row that counts
            loose.append(cells[0])
    seen = [i for i, _ in rows]
    tally = dict.fromkeys(STAGE_VERDICTS, 0)
    for cid, cell in rows:
        m = STAGE_VERDICT.fullmatch(cell)
        if m:
            tally[next((g.upper() for g in m.groups() if g), "backlog")] += 1
        else:
            fails.append(f"{cid} has no valid verdict: {cell!r} (PASS or FAIL P1..P4 alone; anything else, also "
                         "CASE-WRONG and EXTERNAL, needs backlog <id>)")
    if loose:
        fails.append(f"the report has row(s) outside a verdict table for: {', '.join(loose)}")
    if twice(seen):
        fails.append(f"the report has more than one row for: {', '.join(twice(seen))}")
    unknown = [i for i in dict.fromkeys(seen) if i not in cases]
    if unknown:
        fails.append(f"the report has id(s) the case list does not: {', '.join(unknown)}")
    missing = [i for i in cases if i not in seen + loose]
    if missing:
        fails.append(f"{len(missing)} listed case(s) without a verdict or backlog id: {', '.join(missing)}")
    notes.append(f"{len(cases)} listed case(s): " + " · ".join(f"{v} {n}" for v, n in tally.items()))
    return finish(repo, fails, notes, target, "STAGE-TOUR")


def parse(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        sys.exit(0 if argv else 2)
    if argv[0] not in ("check", "stage"):
        die(f"unknown command: {argv[0]} (check | stage)")
    args, rest, i = {"command": argv[0], "review": []}, argv[1:], 0
    while i < len(rest):
        a = rest[i]
        if a.startswith("--"):
            key = a[2:]
            if key not in ("review", "repo", "config") or (key == "review" and argv[0] == "stage") or i + 1 >= len(rest):
                die(f"unknown option or missing value: {a}")
            if key == "review":
                args["review"].append(rest[i + 1])
            else:
                args[key] = rest[i + 1]
            i += 2
        elif "file" in args:
            die(f"one file (slice, closing note or stage tour report), got a second: {a}")
        else:
            args["file"] = a
            i += 1
    if "file" not in args:
        die("usage: tour.py check <slice.md | closing-note.md> [--review f]... [--repo d] [--config f] | "
            "tour.py stage <report.md> [--repo d] [--config f]")
    return args


if __name__ == "__main__":
    parsed = parse(sys.argv[1:])
    sys.exit(stage(parsed) if parsed["command"] == "stage" else check(parsed))
