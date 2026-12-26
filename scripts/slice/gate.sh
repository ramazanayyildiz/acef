#!/bin/bash
# gate.sh --base <ref> --stage dev|integration [--scope docs|affected|full] [--reason "<text>"] [options] <tree>
# gate.sh [--full] [options] <tree>          options: [--allow-dirty] [--config <slice-method.json>] [--profile <profile.json>]
#
# Stack-neutral slice gate (core). Runs the command list a project declares in slice-method.json ("gate.commands")
# inside <tree>, in order, and prints ONE summary line at the end. Adapted from the source project's gate (REB in
# docs/slice-lane/SOURCES.md): same exit codes, same "never run without an explicit tree" rule, same dirty-tree refusal.
#
# Per command: "PASS|FAIL|SKIP <name> <seconds>s" (+ last 20 output lines on FAIL). Output of every command goes to
#   ${GATE_LOG_DIR:-<tree>/.tmp/gate}/<name>.log
# Last line: GATE PASS|FAIL|INCOMPLETE <sha7>[+dirty] <light|full> pass=<n> fail=<n> skip=<n> <seconds>s
# Exit: 0 all PASS, 1 at least one FAIL, 2 usage/prerequisite, 3 no FAIL but something SKIPPED (INCOMPLETE; never success).
# No PASS without tests (ACEF-FIX-03): a gate in which no command ran is FAIL ("no command ran"). A command that exits 0
# but whose output says zero tests ran (core ERE "[Nn]o tests (executed|found|ran)" plus the stack profile's
# "gate": {"zero_tests_patterns": [ERE, …]}) is FAIL ("zero tests executed") unless it carries "allow_empty": true.
# Each pattern is matched on its own (never joined into one ERE: joining renumbers groups and can make two valid
# patterns invalid together) against the log with ANSI colour codes removed; a grep error (exit > 1) is FAIL, never
# "no match". Output that merely quotes the phrase also FAILs; allow_empty is the only way out for that command.
# allow_empty, like full_only and require_clean_tree, must be a JSON boolean; an invalid zero-tests pattern is exit 2.
# Clean tree (unless "require_clean_tree": false or --allow-dirty, which tags the summary +dirty): no tracked change and
# no untracked file that .gitignore does not cover ("??" in git status), submodules included whatever their "ignore"
# setting. Only the gate's own log dir is exempt.
#
# Two gates in one tree at the same time write the same <name>.log: give each its own GATE_LOG_DIR.
#
# Placeholders in "run": {{<key>}} (stack profile, expanded first), then {tree} (absolute tree path) and {port}
# (GATE_PORT, required only if a command uses it). A path reaches the command as one piece of data, whatever is in it: it
# is written with the quoting of the place it stands in (bare, "...", '...', $(...)), and once more when that place is the
# script of "bash -c" or an argument of eval or trap. An ordinary path is put in as plain text, without a look at the
# command. With another path, a command whose quoting the gate cannot follow (such as $'it\'s') is a FAIL "not run", never a
# guess. Not covered: text that gets to a shell in another way (ssh, su -c, make, a variable, a pipe into sh); the path is
# plain text there, as it always was. A line break in a path: FAIL.
# Stack profile (stacks/<stack>/profile.json, "placeholders": {key: command}): --profile, else env SLICE_STACK_PROFILE,
# else "stack_profile" in slice-method.json (relative to the config file's directory). A {{key}} that no profile
# defines (or defines empty), a key that is not lower snake_case, malformed braces ({{{key}}}, unbalanced {{ or }}),
# a control character (NUL included) in a run or a profile value, a {{…}} left after expansion, a bad or duplicate
# name, or an empty run in ANY command is a usage error (exit 2) before any command runs, never an empty command.
# A command with "full_only": true runs only with --full; without --full it is reported as "SKIP <name> (full only)"
# and does NOT make the gate INCOMPLETE (it was not asked for). A command whose {port} is needed but GATE_PORT is unset
# is SKIPPED and makes the gate INCOMPLETE (exit 3), also when it was the only command. Verdict order: any FAIL -> FAIL;
# else any such SKIP -> INCOMPLETE; else no command ran (every command full_only in a light run) -> FAIL; else PASS.
#
# Test scope (owner decision 2026-12-26; method/SLICE_LANE.md "Test budget"). With --base and --stage the gate asks the
# route.py next to it what the diff <base>...HEAD needs: docs | affected | full. Stage dev (developer, reviewer,
# post-merge) owes at most "affected"; stage integration owes the derived scope. No route.py, an error in it, an unknown
# base, no changed file, or uncommitted changes (they are not in the diff): exit 2, never a lighter scope. A diff that
# changes what decides the scope (slice config, stack profile, route.py, this gate) derives "full".
#   --scope asks for another scope, --full means --scope full. Lighter than what is due is refused, at any stage and with
#   any reason. Heavier, also --full at stage dev, needs --reason and is counted as more than what was due. Only the form
#   of the reason is checked: two words of two or more letters, not counting text in <angle brackets>, and no control
#   character (line breaks become spaces). What it says is not judged: "TODO TODO" passes.
#   No option may be given twice.
#   A command runs in the scopes it names: "scopes": ["docs", "affected", "full"] (any of them). Without the key it runs in
#   affected and full; "full_only": true means full, and cannot stand next to "scopes".
#   {affected_tests_file} in "run": the path of a file with one selector per line, allowed only with "scopes": ["affected"].
#   Each gate run has its own such file, in a folder of its own under the log dir, and removes it at the end.
#   Selectors come from file names in the diff: read them line by line ("while IFS= read -r t"), never through $(cat ...).
#   When such a command is due and the affected tests are unknown (an unmapped file without
#   routing.test_map_fallback, or no --base), the gate exits 2 before it runs anything.
#   Without --base the gate runs as it always did, light = affected, --full = full, and says that no scope was derived;
#   "gate": {"require_scope": true} makes a missing --base a usage error.
# Before the last line: SCOPE <scope> stage=<stage> derived=<scope> base=<ref>@<sha7> why=<route.py's reason> [reason=<text>]
# Every run that reaches a verdict adds one JSON line to <git common dir>/acef/gate-runs.jsonl (shared by all worktrees,
# never committed; read by the full_runs detector). "full_started" there: in a full run, a command that runs in no other
# scope started (or any command, when the config has none like that): its log was open and the tree could be entered. A
# command that got no further is a FAIL "not run", and nothing of an older log is printed. A failed write of this line warns
# on stderr and changes nothing.
# Requires: bash, git, python3 (reads JSON with -I, no third-party modules).
set -u

die2() { printf '%s\n' "$*" >&2; exit 2; }
usage() { die2 "usage: gate.sh [--base <ref> --stage dev|integration [--scope docs|affected|full] [--reason <text>]] [--full] [--allow-dirty] [--config <slice-method.json>] [--profile <profile.json>] <tree>   (env: GATE_PORT, GATE_LOG_DIR, SLICE_STACK_PROFILE)"; }

HERE=$(cd "$(dirname "$0")" && pwd -P)
BASE=""; BASESHA=""; STAGE=""; WANT=""; REASON=""; SCOPED=0
FULL=0; ALLOW_DIRTY=0; CONFIG=""; PROFILE=${SLICE_STACK_PROFILE:-}; TREE=""; SEEN=" "
while [ $# -gt 0 ]; do
    case "$SEEN" in *" $1 "*) die2 "$1 is given twice; the gate does not choose between them";; esac
    case "$1" in --*) SEEN="$SEEN$1 ";; esac
    case "$1" in
        --full) FULL=1; shift;;
        --base) [ $# -ge 2 ] && [ -n "$2" ] || usage; BASE=$2; SCOPED=1; shift 2;;
        --stage) [ $# -ge 2 ] || usage; case "$2" in dev|integration) STAGE=$2;; *) usage;; esac; SCOPED=1; shift 2;;
        --scope) [ $# -ge 2 ] || usage; case "$2" in docs|affected|full) WANT=$2;; *) usage;; esac; shift 2;;
        --reason) [ $# -ge 2 ] || usage; REASON=$2; shift 2;;
        --allow-dirty) ALLOW_DIRTY=1; shift;;
        --config) [ $# -ge 2 ] || usage; CONFIG=$2; shift 2;;
        --profile) [ $# -ge 2 ] || usage; PROFILE=$2; shift 2;;
        -h|--help) usage;;
        -*) printf 'unknown option: %s\n' "$1" >&2; usage;;
        *) [ -z "$TREE" ] || usage; TREE=$1; shift;;
    esac
done
[ -n "$TREE" ] || die2 "gate.sh needs an explicit tree argument (your own worktree). It never defaults to the main tree."
[ -d "$TREE" ] || die2 "tree not found: $TREE"
TREE=$(cd "$TREE" && pwd -P)
[ "$(git -C "$TREE" rev-parse --show-toplevel </dev/null 2>/dev/null)" = "$TREE" ] || die2 "$TREE is not the root of a git working tree"
CONFIG=${CONFIG:-$TREE/slice-method.json}
[ -f "$CONFIG" ] || die2 "config not found: $CONFIG"
command -v python3 >/dev/null 2>&1 || die2 "python3 not found"
[ "$FULL" != 1 ] || [ "${WANT:-full}" = full ] || die2 "--full means --scope full; it cannot stand next to --scope $WANT"
[ "$FULL" != 1 ] || WANT=full
if [ "$SCOPED" = 1 ]; then
    [ -n "$BASE" ] && [ -n "$STAGE" ] || die2 "--base and --stage go together: --base <ref the change is merged into> --stage dev|integration"
    BASESHA=$(git -C "$TREE" rev-parse --verify --quiet --end-of-options "$BASE^{commit}" </dev/null) || die2 "--base $BASE is not a commit in $TREE"
elif [ -n "$WANT" ] && [ "$WANT" != full ]; then
    die2 "--scope $WANT needs --base <ref> and --stage dev|integration: without them no scope is derived to compare it with"
fi

if [ -n "${GATE_PORT:-}" ]; then
    case "$GATE_PORT" in ''|*[!0-9]*) die2 "GATE_PORT must be a number: $GATE_PORT";; esac
fi

# Read config -> "ZT<TAB><zero-tests ERE>" lines, then TSV lines: name<TAB>scopes (comma-joined, never empty)<TAB>timeout<TAB>require_clean<TAB>allow_empty<TAB>run (run last; tabs refused)
[ -z "$PROFILE" ] || [ -f "$PROFILE" ] || die2 "stack profile not found: $PROFILE"
# The whole command list is validated and every placeholder resolved BEFORE anything runs: on any error the parser
# prints only one "ERR …" line and the gate exits 2 without executing a command (R1/F1 of PR #1).
PARSED=$(python3 -I - "$CONFIG" "$PROFILE" "$SCOPED" <<'PY'
import json, os, re, sys
def err(msg):
    print(f"ERR {msg}"); sys.exit(0)
try:
    cfg = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception as e:
    err(f"config is not valid JSON: {e}")
if not isinstance(cfg, dict):
    err("config must be a JSON object")
prof_path = sys.argv[2]
if not prof_path and "stack_profile" in cfg:
    if not isinstance(cfg["stack_profile"], str) or not cfg["stack_profile"]:
        err("stack_profile must be a non-empty path")
    prof_path = os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), cfg["stack_profile"])
holders = {}
zt = ["[Nn]o tests (executed|found|ran)"]
if prof_path:
    try:
        prof = json.load(open(prof_path, encoding="utf-8"))
    except Exception as e:
        err(f"stack profile {prof_path} unreadable: {e}")
    if not isinstance(prof, dict) or not isinstance(prof.get("placeholders"), dict):
        err(f"stack profile {prof_path} has no placeholders object")
    holders = prof["placeholders"]
    pg = prof.get("gate", {})
    zt_extra = pg.get("zero_tests_patterns", []) if isinstance(pg, dict) else None
    if not isinstance(zt_extra, list) or not all(isinstance(p, str) and p and "\n" not in p and "\t" not in p for p in zt_extra):
        err(f"stack profile {prof_path}: gate.zero_tests_patterns must be a list of non-empty one-line ERE strings")
    zt += zt_extra
import subprocess
for p in zt:   # checked with the grep that will run them (exit 2 = invalid pattern)
    if subprocess.run(["grep", "-E", "-e", p], input=b"", capture_output=True).returncode > 1:
        err(f"zero-tests pattern {p!r} is not a valid ERE (stack profile gate.zero_tests_patterns)")
KEY = re.compile(r"(?<!\{)\{\{([a-z0-9_]+)\}\}(?!\})")
CTRL = re.compile(r"[\x00-\x1f\x7f]")
def expand(r, i):
    if CTRL.search(r):
        err(f"gate.commands[{i}] run contains a control character")
    rest = KEY.sub("", r)
    if "{{" in rest or "}}" in rest:
        err(f"gate.commands[{i}] has malformed placeholder braces (only {{{{lower_snake_key}}}} is allowed)")
    missing = []
    def sub(m):
        v = holders.get(m.group(1))
        if not isinstance(v, str) or not v.strip():
            missing.append(m.group(1))
            return ""
        if CTRL.search(v):
            missing.append(m.group(1) + " (control character in value)")
            return ""
        return v
    out = KEY.sub(sub, r)
    if missing:
        err(f"gate.commands[{i}] uses {{{{{missing[0]}}}}} but the stack profile does not define it (or it is empty)")
    left = re.search(r"\{\{[^}]*\}\}|\{\{|\}\}", out)
    if left:
        err(f"gate.commands[{i}] has an unresolved placeholder {left.group(0)!r} after expansion (keys are lower snake_case; profile values are not expanded again)")
    return out
g = cfg.get("gate")
if not isinstance(g, dict) or not isinstance(g.get("commands"), list) or not g["commands"]:
    err("gate.commands missing or empty")
if set(g) - {"commands", "require_clean_tree", "require_scope"}:
    err("gate has an unknown control field")
if "require_clean_tree" in g and type(g["require_clean_tree"]) is not bool:
    err("gate.require_clean_tree must be a boolean")
if "require_scope" in g and type(g["require_scope"]) is not bool:
    err("gate.require_scope must be a boolean")
if g.get("require_scope") and sys.argv[3] != "1":
    err("gate.require_scope is true: pass --base <ref> and --stage dev|integration, the gate takes its test scope from the diff")
clean = "1" if g.get("require_clean_tree", True) else "0"
SCOPES = ("docs", "affected", "full")
seen, rows = set(), []
for i, c in enumerate(g["commands"]):
    if not isinstance(c, dict) or not isinstance(c.get("name"), str) or not isinstance(c.get("run"), str):
        err(f"gate.commands[{i}] needs string name and run")
    if set(c) - {"name", "run", "full_only", "timeout_s", "allow_empty", "scopes"}:
        err(f"gate.commands[{i}] has an unknown control field")
    if "full_only" in c and type(c["full_only"]) is not bool:
        err(f"gate.commands[{i}] full_only must be a boolean")
    if "allow_empty" in c and type(c["allow_empty"]) is not bool:
        err(f"gate.commands[{i}] allow_empty must be a boolean")
    if "scopes" in c:
        sc = c["scopes"]
        if not isinstance(sc, list) or not sc or not all(isinstance(x, str) and x in SCOPES for x in sc) or len(set(sc)) != len(sc):
            err(f"gate.commands[{i}] scopes must be a non-empty list of docs, affected, full, each at most once")
        if "full_only" in c:
            err(f"gate.commands[{i}] has full_only and scopes; write only one of them")
    if "timeout_s" in c and (type(c["timeout_s"]) is not int or c["timeout_s"] < 1):
        err(f"gate.commands[{i}] timeout_s must be an integer >= 1")
    n = c["name"]
    if not re.fullmatch(r"[a-z0-9][a-z0-9_-]*", n) or n in seen:
        err(f"gate.commands[{i}] bad or duplicate name: {n!r}")
    r = expand(c["run"], i)
    if not r.strip():
        err(f"gate.commands[{i}] run is empty")
    if "\t" in r or "\n" in r:
        err(f"gate.commands[{i}] run must be one line without tabs")
    scopes = c.get("scopes") or (["full"] if c.get("full_only", False) else ["affected", "full"])
    if "{affected_tests_file}" in r and scopes != ["affected"]:
        err(f"gate.commands[{i}] uses {{affected_tests_file}}, so it needs \"scopes\": [\"affected\"]; the full suite is another command")
    seen.add(n)
    t = c.get("timeout_s", 0)
    rows.append("\t".join([n, ",".join(scopes), str(t), clean, "1" if c.get("allow_empty", False) else "0", r]))
for p in zt:
    print("ZT\t" + p)   # one line per pattern; command names are lower-case, so no row starts with "ZT"
print("\n".join(rows))
PY
)
ERRLINE=$(printf '%s\n' "$PARSED" | grep -m1 '^ERR ' || true)
[ -z "$ERRLINE" ] || die2 "${ERRLINE#ERR }"
ZTS=$(printf '%s\n' "$PARSED" | sed -n 's/^ZT	//p')        # "ZT<TAB><ERE>" lines: one zero-tests pattern each
PARSED=$(printf '%s\n' "$PARSED" | grep -v '^ZT	')
[ -n "$ZTS" ] && [ -n "$PARSED" ] || die2 "gate.commands could not be read"
ESC=$(printf '\033')
zero_tests() { # <log>: 0 = a pattern matched (ZTHIT), 1 = none, 2 = grep error on a pattern (ZTERR)
    local p r=1
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        sed "s/${ESC}\[[0-9;]*[A-Za-z]//g" "$1" | grep -Eq -- "$p" 2>/dev/null
        case $? in 0) ZTHIT=$p; return 0;; 1) ;; *) ZTERR=$p; r=2;; esac
    done <<EOZ
$ZTS
EOZ
    return "$r"
}

REQUIRE_CLEAN=$(printf '%s\n' "$PARSED" | head -n 1 | cut -f4)
LOGDIR=${GATE_LOG_DIR:-$TREE/.tmp/gate}
mkdir -p "$LOGDIR" || die2 "cannot create log dir: $LOGDIR"
LOGDIR=$(cd "$LOGDIR" && pwd -P)
# Clean = no tracked change AND no untracked, non-ignored file ("??"). The gate's own log dir is the only exclusion.
set -- .
case "$LOGDIR/" in "$TREE"/?*) set -- . ":(exclude,top,literal)${LOGDIR#"$TREE"/}";; esac
DIRTYTAG=""
DIRTY=$(git -C "$TREE" status --porcelain --untracked-files=all --ignore-submodules=none -- "$@" </dev/null)
if [ -n "$DIRTY" ]; then
    if [ "$REQUIRE_CLEAN" = 1 ] && [ "$ALLOW_DIRTY" != 1 ]; then
        printf 'dirty tree (changed or untracked files); commit, remove or .gitignore them, or pass --allow-dirty to run anyway:\n' >&2
        printf '%s\n' "$DIRTY" | head -n 20 >&2; exit 2
    fi
    DIRTYTAG="+dirty"
fi
SHA7=$(git -C "$TREE" rev-parse --short=7 HEAD </dev/null)
SHA=$(git -C "$TREE" rev-parse HEAD </dev/null)

# ---- test scope: what runs (RUNS), what the stage owes (DUE), what the diff needs (DERIVED)
RUNS=${WANT:-affected}; DUE=""; DERIVED=""; KNOWN=0; SELFILE=""
MODE=light; [ "$RUNS" = full ] && MODE=full
SCOPELINE="SCOPE none derived (no --base): ran $MODE"
if [ "$SCOPED" = 1 ]; then
    [ -z "$DIRTY" ] || die2 "uncommitted or untracked changes are not in $BASE...HEAD, so no test scope can be derived; commit them first"
    [ -f "$HERE/route.py" ] || die2 "$HERE/route.py not found: the gate cannot derive the test scope (copy route.py next to gate.sh)"
    # route.py's answer and the selectors belong to this run alone: another gate may be running in the same tree
    RUNDIR=$(mktemp -d "$LOGDIR/run.XXXXXX") || die2 "cannot create a folder for this run in $LOGDIR"
    trap 'rm -rf "$RUNDIR"' EXIT
    SELFILE=$RUNDIR/affected-tests.txt
    CONFIG=$(cd "$(dirname "$CONFIG")" && pwd -P)/$(basename "$CONFIG")
    set -- scope --repo "$TREE" --base "$BASESHA" --head "$SHA" --stage "$STAGE" --config "$CONFIG"
    [ -z "$PROFILE" ] || set -- "$@" --profile "$(cd "$(dirname "$PROFILE")" && pwd -P)/$(basename "$PROFILE")"
    python3 -I "$HERE/route.py" "$@" >"$RUNDIR/scope.json" </dev/null || die2 "route.py could not derive the test scope (above); the gate never falls back to a lighter one"
    DECIDED=$(python3 -I - "$RUNDIR/scope.json" "$SELFILE" "$WANT" "$REASON" "$TREE" "$BASESHA...$SHA" "$STAGE" "$HERE" <<'PY'
import json, os, re, subprocess, sys
path, selfile, want, reason, tree, diff, stage, here = sys.argv[1:]
S = ["docs", "affected", "full"]
def err(msg):
    print("ERR " + msg); sys.exit(0)
try:
    d = json.load(open(path, encoding="utf-8"))
    derived, due, tests, unmapped = S.index(d["test_scope"]), S.index(d["stage_scope"]), d["affected_tests"], d["unmapped"]
    changed, known, why = d["changed"], d["affected_known"], d["test_scope_reason"]
except (OSError, ValueError, KeyError, TypeError) as e:
    err(f"route.py gave no usable test scope ({type(e).__name__}: {e}); is it as new as gate.sh?")
if not changed:
    err("nothing changed between --base and HEAD, so there is nothing to derive a test scope from; after a merge use --base <merge>^1")
# route.py says "full" when the diff changes what decides the scope. A changed route.py cannot be asked about itself, so
# the gate looks at the two scripts on its own, by their place in their own checkout.
for script in ("route.py", "gate.sh"):
    for p in {os.path.join(here, script), os.path.realpath(os.path.join(here, script))}:
        place = subprocess.run(["git", "-C", os.path.dirname(p), "rev-parse", "--show-prefix"], capture_output=True)
        if place.returncode:
            continue   # not in a repository, so in no diff
        rel = os.fsdecode(place.stdout).rstrip("\n") + os.path.basename(p)
        rc = subprocess.run(["git", "-C", tree, "diff", "--quiet", "--no-renames", diff, "--", ":(top,literal)" + rel],
                            stderr=subprocess.DEVNULL).returncode
        if rc > 1:
            err(f"git could not tell whether the diff changes {ascii(rel)}")
        if rc:
            derived, due = 2, max(due, S.index("affected" if stage == "dev" else "full"))
            why = f"the diff changes {ascii(rel)}, which decides the test scope"
run = S.index(want) if want else due
reason = " ".join(reason.split())
if run < due:
    err(f"--scope {S[run]} is lighter than what is due here: {S[due]} ({why}); the gate does not run less")
words = re.findall(r"[^\W\d_]{2,}", re.sub(r"<[^>]*>", " ", reason))
if run > due and (len(words) < 2 or re.search(r"[\x00-\x1f\x7f]", reason)):
    err(f"--scope {S[run]} is more than what is due here: {S[due]} ({why}); say why with --reason: two words of two or more letters, <...> does not count")
with open(selfile, "w", encoding="utf-8", errors="surrogateescape") as fh:
    fh.writelines(t + "\n" for t in tests)
print(S[run]); print(S[due]); print(S[derived]); print("1" if known else "0")
print(why); print(", ".join(ascii(f) for f in unmapped[:5]) or "-"); print(reason if run > due else "")
PY
    ) || die2 "the test scope could not be decided"
    case "$DECIDED" in "ERR "*) die2 "${DECIDED#ERR }";; esac
    { read -r RUNS; read -r DUE; read -r DERIVED; read -r KNOWN; read -r WHY; read -r UNMAPPED; read -r REASON; } <<EOS
$DECIDED
EOS
    case "$RUNS:$KNOWN" in docs:[01]|affected:[01]|full:[01]) ;; *) die2 "the test scope could not be decided";; esac
    MODE=light; [ "$RUNS" = full ] && MODE=full
    SCOPELINE="SCOPE $RUNS stage=$STAGE derived=$DERIVED base=$BASE@$(git -C "$TREE" rev-parse --short=7 "$BASESHA" </dev/null) why=$WHY${REASON:+ reason=$REASON}"
fi
if [ "$RUNS" = affected ] && [ "$KNOWN" != 1 ] && printf '%s\n' "$PARSED" | grep -Fq '{affected_tests_file}'; then
    [ "$SCOPED" = 1 ] || die2 "a gate command runs the affected tests: pass --base <ref> and --stage dev|integration so that they can be derived"
    [ "$UNMAPPED" != - ] || die2 "no affected test exists for this diff ($WHY); drop --scope affected"
    die2 "the affected tests are unknown: add a routing.test_map entry for $UNMAPPED, or a routing.test_map_fallback that this diff does not delete (the wider set for files without an entry). A full run instead (--scope full with a --reason) is counted as more than what is due"
fi

expand() { # <run>: fills in {tree}, {port} and {affected_tests_file}; exit 1 with the reason on stdout = it could not
    python3 -I - "$1" "$TREE" "${GATE_PORT:-}" "$SELFILE" <<'PY'
import itertools, os, re, shlex, sys
run, *values = sys.argv[1:]
values = dict(zip(("tree", "port", "affected_tests_file"), values))
HOLE = re.compile(r"\{(tree|port|affected_tests_file)\}")
PLAIN = re.compile(r"[\w@%+=:,./\u0080-\U0010ffff-]+")   # means itself to a shell, with and without quotes
# how any other value is written, by what it stands in, so that the shell reads back exactly the value
WRITE = {"": shlex.quote, "'": lambda v: v.replace("'", "'\\''"),
         '"': lambda v: re.sub(r'([$`"\\])', r"\\\1", v), "`": lambda v: re.sub(r"([$`\\])", r"\\\1", v),
         "${": lambda v: '"' + WRITE['"'](v) + '"'}   # in "${x:-here}" a bare } or ' of the value would count
def refuse(why):
    sys.stdout.buffer.write(os.fsencode(why)); sys.exit(1)
def lost(what):
    refuse(f"the path has a character with a meaning to the shell, and the gate cannot tell how the shell reads it here ({what})")
def is_script(words):
    """Is the next word of this command shell text again: the script of "bash -c", or an argument of eval or trap?"""
    command = [w for w in words if not re.fullmatch(r"\w+=.*|if|then|elif|else|while|until|do|time|command|!|\{", w)]
    if command[:1] and command[0] in ("eval", "trap", "echo", "printf", "grep", "test", "["):
        return command[0] in ("eval", "trap")   # the others only name a shell: echo bash -c ...
    for i, w in enumerate(words):
        if os.path.basename(w) in ("sh", "bash", "dash", "ash", "ksh", "zsh"):
            script, options = False, iter(words[i + 1:])
            for o in options:
                if o[:1] not in ("-", "+"):
                    break   # a script file, or the script itself: what follows are its arguments
                script = script or bool(re.fullmatch(r"-[A-Za-z]*c[A-Za-z]*", o))
                if re.fullmatch(r"[-+][A-Za-z]*[oO]", o):
                    next(options, None)   # -o <name>
            else:
                if script:
                    return True
    return False
def scan(text):
    """For each placeholder in a shell text: what it stands in (a key of WRITE each), innermost first. What this does not
    follow to the end is refused, never guessed."""
    holes, stack, i = [], [], 0
    def push(end):   # a text of its own: the whole, (...), $(...) or ${...}
        stack.append({"end": end, "quote": "", "words": [], "word": None, "holes": [], "case": 0, "target": False})
    def add(part):
        stack[-1]["word"] = (stack[-1]["word"] or "") + part
    def end_word():
        f = stack[-1]
        if (f["holes"] or "eval" in f["words"]) and f["word"] is not None and is_script(f["words"]):   # eval joins its arguments
            inner = scan(f["word"])
            if len(inner) != len(f["holes"]): lost("a placeholder in pieces")
            for hole, more in zip(f["holes"], inner):
                holes[hole][:0] = more
        if f["word"] is not None:
            if not f["target"]: f["words"].append(f["word"])   # the target of a redirect is no word of the command
            f["target"] = False; f["case"] += {"case": 1, "esac": -1}.get(f["word"], 0)
        f["word"], f["holes"] = None, []
    push("")
    while i < len(text):
        f, c, m = stack[-1], text[i], HOLE.match(text, i)
        quote = next(g["quote"] for g in reversed(stack) if g["quote"] or g["end"] != "}")   # ${...} keeps the quotes around it
        if m:
            f["holes"].append(len(holes)); add(m.group()); i = m.end()
            holes.append(["${" if quote and not f["quote"] else quote]); continue
        i += 1
        if quote == "'":
            if c == "'": f["quote"] = ""
            else: add(c)
        elif c == "\\" and i < len(text):
            if HOLE.match(text, i) and not quote: lost("a backslash before it")
            if HOLE.match(text, i): add(c)
            else: add(text[i] if not quote or text[i] in '$`"\\' else c + text[i]); i += 1
        elif c == "`":   # read twice: its text without one level of backslashes is a shell text
            end = i
            while end < len(text) and text[end] != "`":
                end += 2 if text[end] == "\\" else 1
            inner = scan(re.sub(r'\\([$`"\\])' if quote else r"\\([$`\\])", r"\1", text[i:end]))
            if end >= len(text) or len(inner) != len(HOLE.findall(text, i, end)): lost("`...`")
            holes.extend(place + ["`"] for place in inner); add(c); i = end + 1
        elif c == "$" and text[i:i + 1] in ("(", "{"): add(c); push(")" if text[i] == "(" else "}"); i += 1
        elif c == "$" and text[i:i + 1] == "'" and not quote and not re.match(r"'(?:[^'{]*[^'{\\])?'", text[i:]):
            lost("$'...'")   # \' in it ends the quotes for one shell and not for another; $'\n' is the same for both
        elif c == f["end"] and not f["quote"]:
            end_word(); f["words"] = []
            if f["case"] < 1: stack.pop()   # else it ends a pattern: case x in a) ...
        elif c == '"': f["quote"] = "" if f["quote"] else c; add("")
        elif quote: add(c)
        elif c == "'": f["quote"] = c; add("")
        elif c == "#" and f["word"] is None and f["end"] != "}":   # a comment
            holes.extend([""] for _ in HOLE.findall(text, i)); break
        elif c in " \t": end_word()
        elif c in "&|" and (text[i - 2:i - 1] in ("<", ">") or text[i - 1:i + 1] == "&>"): end_word()   # >&, >|, &>
        elif c in "<>":
            if (f["word"] or "").isdigit(): f["word"] = None   # 2>
            end_word(); f["target"] = True
        elif c in ";&|()" and f["end"] != "}":
            end_word(); f["words"] = []
            if c == "(": push(")")
        else: add(c)
    if len(stack) > 1 or stack[0]["quote"]: lost("a quote or a bracket stays open")
    end_word()
    return holes
# a command whose values are all plain is not even looked at: plain text replacement, as it always was
odd = any(v and not PLAIN.fullmatch(v) for v in values.values())
places = iter(scan(run)) if odd else itertools.repeat([])
def fill(m):
    v = values[m.group(1)]
    if not v or "\n" in v:
        refuse(f"{m.group(0)} is {ascii(v)}: " + ("a line break cannot stand in a command" if v else "empty"))
    for place in next(places):
        v = WRITE[place](v)
    return v
sys.stdout.buffer.write(os.fsencode(HOLE.sub(fill, run)))
PY
}
run_with_timeout() { # <seconds> <cmd>; 0 seconds = no timeout
    if [ "$1" -gt 0 ] && command -v timeout >/dev/null 2>&1; then timeout "$1" sh -c "$2"
    elif [ "$1" -gt 0 ] && command -v gtimeout >/dev/null 2>&1; then gtimeout "$1" sh -c "$2"
    else sh -c "$2"; fi
}

# A command with only the scope "full" is what makes a full run a full run; without one, every command is.
ONLYFULL=$(printf '%s\n' "$PARSED" | cut -f2 | grep -cx full); FULLSTARTED=0
PASSN=0; FAILN=0; SKIPN=0; START=$(date +%s)
while IFS="$(printf '\t')" read -r NAME SCOPES TMO _CLEAN ALLOWEMPTY RUN; do
    [ -n "$NAME" ] || continue
    case ",$SCOPES," in
        *",$RUNS,"*) ;;
        ,full,) printf 'SKIP %s (full only)\n' "$NAME"; continue;;
        *) printf 'SKIP %s (runs in scope %s)\n' "$NAME" "$SCOPES"; continue;;
    esac
    case "$RUN" in
        *"{port}"*) if [ -z "${GATE_PORT:-}" ]; then printf 'SKIP %s (needs GATE_PORT)\n' "$NAME"; SKIPN=$((SKIPN + 1)); continue; fi;;
    esac
    # A command has started once its log is open (so what stands in it is of this run) and the tree can be entered.
    STARTED=0; WHYNOT="cannot write $LOGDIR/$NAME.log"; CMD=$RUN; T0=$(date +%s)
    {
        case "$RUN" in *"{tree}"*|*"{port}"*|*"{affected_tests_file}"*) CMD=$(expand "$RUN") || { WHYNOT=${CMD:-its placeholders could not be filled in}; CMD=""; };; esac
        if [ -z "$CMD" ]; then printf '%s\n' "$WHYNOT"
        elif ! ( cd "$TREE" ); then WHYNOT="cannot enter $TREE"
        else STARTED=1; ( cd "$TREE" && run_with_timeout "$TMO" "$CMD" ); RC=$?; fi
    } >"$LOGDIR/$NAME.log" 2>&1 </dev/null
    if [ "$STARTED" != 1 ]; then printf 'FAIL %s 0s not run: %s\n' "$NAME" "$WHYNOT"; FAILN=$((FAILN + 1)); continue; fi
    if [ "$RUNS" = full ] && { [ "$SCOPES" = full ] || [ "$ONLYFULL" -eq 0 ]; }; then FULLSTARTED=1; fi
    DT=$(( $(date +%s) - T0 ))
    ZTRC=1
    if [ "$RC" -eq 0 ] && [ "$ALLOWEMPTY" != 1 ]; then zero_tests "$LOGDIR/$NAME.log"; ZTRC=$?; fi
    if [ "$ZTRC" -eq 0 ]; then
        printf 'FAIL %s %ss zero tests executed (matched %s; log %s; mark the command "allow_empty": true if that is intended)\n' "$NAME" "$DT" "$ZTHIT" "$LOGDIR/$NAME.log"
        FAILN=$((FAILN + 1))
    elif [ "$ZTRC" -gt 1 ]; then
        printf 'FAIL %s %ss zero-tests check could not run pattern %s (grep error; log %s)\n' "$NAME" "$DT" "$ZTERR" "$LOGDIR/$NAME.log"
        FAILN=$((FAILN + 1))
    elif [ "$RC" -eq 0 ]; then printf 'PASS %s %ss\n' "$NAME" "$DT"; PASSN=$((PASSN + 1))
    else
        printf 'FAIL %s %ss exit=%s (log %s)\n' "$NAME" "$DT" "$RC" "$LOGDIR/$NAME.log"
        tail -n 20 "$LOGDIR/$NAME.log" | sed 's/^/    /'
        FAILN=$((FAILN + 1))
    fi
done <<EOF2
$PARSED
EOF2

TOTAL=$(( $(date +%s) - START ))
if [ "$FAILN" -gt 0 ]; then VERDICT=FAIL; RC=1
elif [ "$SKIPN" -gt 0 ]; then VERDICT=INCOMPLETE; RC=3
elif [ "$PASSN" -eq 0 ]; then VERDICT=FAIL; RC=1; printf 'no command ran (a gate that ran nothing is never PASS)\n'
    [ "$RUNS" != docs ] || printf 'only documents changed, and no gate command is marked for that: add "scopes": ["docs", "affected", "full"] to the ones that check documents\n'
else VERDICT=PASS; RC=0; fi
# One line per run, before the last line so that the verdict stays last. It never changes the verdict.
RAN=$MODE; [ "$SCOPED" = 1 ] && RAN=$RUNS
python3 -I - "$(cd "$TREE" && cd "$(git rev-parse --git-common-dir)" && pwd -P)" "$SHA" "$BASESHA" "$STAGE" "$DERIVED" "$DUE" \
    "$RAN" "$FULLSTARTED" "$REASON" "$VERDICT" "$TOTAL" <<'PY' || printf 'WARN gate-runs.jsonl was not written; the verdict stands\n' >&2
import datetime, json, os, sys
common, sha, base, stage, derived, due, scope, started, reason, verdict, seconds = sys.argv[1:]
row = {"ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "sha": sha, "base": base or None,
       "stage": stage or None, "derived": derived or None, "due": due or None, "scope": scope,
       "full_started": started == "1", "reason": reason, "verdict": verdict, "seconds": int(seconds)}
try:
    if not common:
        raise OSError("no git common dir")
    os.makedirs(os.path.join(common, "acef"), exist_ok=True)
    fd = os.open(os.path.join(common, "acef", "gate-runs.jsonl"), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o644)
    os.write(fd, (json.dumps(row) + "\n").encode("ascii"))   # one write: parallel gates do not mix their lines
    os.close(fd)
except OSError as e:
    print(f"gate.sh: {e}", file=sys.stderr); sys.exit(1)
PY
printf '%s\n' "$SCOPELINE"
printf 'GATE %s %s%s %s pass=%s fail=%s skip=%s %ss\n' "$VERDICT" "$SHA7" "$DIRTYTAG" "$MODE" "$PASSN" "$FAILN" "$SKIPN" "$TOTAL"
exit "$RC"
