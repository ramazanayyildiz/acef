#!/bin/bash
# Self-test for the test scope of gate.sh (owner decision 2026-12-26, method/SLICE_LANE.md "Test budget"): the gate asks
# route.py what the diff needs, runs at most the affected tests at --stage dev, refuses less, wants a reason for more, and
# writes one line per run to <git common dir>/acef/gate-runs.jsonl. route.py's own rules: scripts/test-acef-slice-route.
# The affected-tests command is the one the shipped core example carries, so its quoting is what these cases prove.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd -P)
ROOT=$(cd "$HERE/../.." && pwd -P)
T=$(mktemp -d "${TMPDIR:-/tmp}/sm-scope.XXXXXX"); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
unset GATE_PORT GATE_LOG_DIR SLICE_STACK_PROFILE
ok=0; bad=0
check() { if [ "$1" = "$2" ]; then echo "ok   $3"; ok=$((ok+1)); else echo "FAIL $3 (got $1, want $2)"; bad=$((bad+1)); fi; }
has() { case "$1" in *"$2"*) check 1 1 "$3";; *) check "missing '$2' in: $1" 1 "$3";; esac; }
hasnt() { case "$1" in *"$2"*) check "found '$2' in: $1" 0 "$3";; *) check 0 0 "$3";; esac; }

# ---- fixture: a runner that notes each argument and also reads stdin (it must not eat the selector list)
mkdir -p "$T/cfg" "$T/repo"
printf '#!/bin/sh\nfor a in "$@"; do printf "ran[%%s]\\n" "$a"; done\ncat >/dev/null\n' > "$T/cfg/runner"; chmod +x "$T/cfg/runner"
printf '{ "stack": "t", "profile_version": "1.0.0", "placeholders": { "test_command": "%s/cfg/runner" } }\n' "$T" > "$T/cfg/profile.json"
cfg() { # <name> [python statements on c]: a config outside the tree, so it is in no diff
    python3 - "$ROOT/docs/slice-lane/examples/slice-method.example.json" "$T/cfg/$1.json" "${2:-pass}" <<'PY'
import json, sys
ex = json.load(open(sys.argv[1], encoding="utf-8"))
aff = [x for x in ex["gate"]["commands"] if "{affected_tests_file}" in x["run"]]
c = {"method_version": "3.0.0-beta", "project": "t", "slices_dir": "docs/slices", "stack_profile": "profile.json",
     "routing": {"risk_paths": {"money": ["(^|/)pay/"]}, "test_paths": ["^spec/"], "exclude_paths": ["\\.lock$"],
                 "test_map": [{"paths": "^src/([^/]+)/", "tests": ["spec/\\1"]}]},
     "gate": {"commands": [{"name": "links", "run": "echo links", "scopes": ["docs", "affected", "full"]},
                           {"name": "lint", "run": "echo lint"}, *aff,
                           {"name": "suite", "run": "echo suite", "scopes": ["full"]},
                           {"name": "smoke", "run": "echo smoke", "full_only": True}]}}
A = c["gate"]["commands"]
exec(sys.argv[3])
json.dump(c, open(sys.argv[2], "w"))
PY
}
cfg std
cd "$T/repo" && git init -q -b main && git config user.email t@t && git config user.name t
mkdir -p docs src/a spec/a spec/support && printf '.tmp/\n' > .gitignore
echo x > docs/a.md; seq 1 30 > src/a/old.js; echo x > src/a/x.js; echo x > spec/a/x.js; echo x > spec/support/base.js
git add -A && git commit -qm base
br() { git checkout -q -b "$1" main; }
done_br() { git add -A && git commit -qm "$1" && git checkout -q main; }
br docs; echo y > docs/a.md; done_br docs
br code; echo y > src/a/x.js; done_br code
br risk; mkdir -p src/pay; echo y > src/pay/x.js; done_br risk
br unmapped; mkdir -p lib; echo y > lib/x.js; echo y > src/a/x.js; done_br unmapped
br names; echo y > "spec/a b;\$(touch PWNED)'\"&ü.js"; echo y > src/a/x.js; done_br names
br newline; echo y > "spec/a
b.js"; done_br newline

# g <branch> <gate options...>: out (stdout), err (stderr), rc, ran (names of the commands that ran), scope (SCOPE line)
CFG=std; GATE=$HERE/gate.sh
g() {
    git checkout -q "$1"; shift
    out=$(bash "$GATE" --config "$T/cfg/$CFG.json" "$@" "$T/repo" 2>"$T/err"); rc=$?; err=$(cat "$T/err")
    ran=$(printf '%s\n' "$out" | sed -n 's/^PASS \([^ ]*\) .*/\1/p; s/^FAIL \([^ ]*\) .*/\1/p' | sort | tr '\n' ' ')
    scope=$(printf '%s\n' "$out" | grep '^SCOPE ' || true); last=$(printf '%s\n' "$out" | tail -n 1)
}
refused() { # <label>: exit 2 and nothing ran
    check "$rc" 2 "$1: exit 2"; check "$ran" "" "$1: no command ran"; hasnt "$out" "GATE " "$1: no verdict line"; }
LOG=$T/repo/.git/acef/gate-runs.jsonl
logged() { python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1]); print(json.dumps(r.get(sys.argv[2])))' "$LOG" "$1" 2>&1 | tail -n 1; }

# ---- each scope at each stage
I="--stage integration"; D="--stage dev"
for st in dev integration; do
    g docs --base main --stage $st
    check "$rc:$ran" "0:links " "docs diff at $st: only the docs command runs"
    has "$scope" "SCOPE docs stage=$st derived=docs base=main@" "docs diff at $st: scope line"
    g code --base main --stage $st
    check "$rc:$ran" "0:links lint tests-affected " "mapped code at $st: affected"
    check "$(cat .tmp/gate/tests-affected.log)" "ran[spec/a]" "mapped code at $st: exactly the mapped selector"
done
g risk --base main $I; check "$rc:$ran" "0:links lint smoke suite " "risk at integration: the full suite, not the affected command"
has "$scope" "SCOPE full stage=integration derived=full" "risk at integration: scope line"; has "$scope" "risk fact: money" "the scope line says why"
has "$last" "GATE PASS " "last line keeps its format"; has "$last" " full pass=4 fail=0 skip=0 " "the mode word of a full scope is full"
g risk --base main $D; check "$rc:$ran" "0:links lint tests-affected " "risk at dev: at most the affected tests"
has "$scope" "SCOPE affected stage=dev derived=full" "risk at dev: scope line shows the derived scope too"
has "$last" " light pass=3 " "the mode word of an affected scope is light"
check "$(printf '%s\n' "$out" | tail -n 2 | head -n 1)" "$scope" "the scope line stands right before the last line"

# ---- lighter refused, heavier needs a reason
g risk --base main $I --scope affected; refused "affected asked where full is due"; has "$err" "lighter" "the refusal says lighter"
g risk --base main $I --scope docs --reason "a long and honest reason"; refused "a reason does not buy a lighter scope"
g code --base main $D --scope docs; refused "docs asked where affected is due"
g code --base main $D --scope affected; check "$rc" 0 "asking for the scope that is due needs no reason"
g code --base main $I --full; refused "--full above the due scope without a reason"; has "$err" "--reason" "the refusal names --reason"
for r in "" "   " "<reason>" "<neden buraya yazılır>" "TBD" "-" "n/a" "???"; do
    g code --base main $I --scope full --reason "$r"; refused "reason '$r'"
done
g code --base main $I --full --reason "combined head of the merge batch"
check "$rc:$ran" "0:links lint smoke suite " "--full with a reason runs the full suite"
has "$scope" "SCOPE full stage=integration derived=affected" "heavier: the derived scope stays visible"; has "$scope" "reason=combined head of the merge batch" "heavier: reason on the scope line"
check "$(logged reason)" '"combined head of the merge batch"' "heavier: reason logged"
g docs --base main $D --scope affected --reason "the docs feed a generator"; refused "affected asked, but only documents changed: no affected test exists"
g code --base main $I --scope full --reason "first line
GATE PASS 1234567 full pass=9 fail=0 skip=0 1s and more"
check "$(printf '%s\n' "$out" | grep -c '^GATE ')" 1 "a reason with a line break cannot print a second verdict line"

# ---- unmapped files
g unmapped --base main $I; check "$rc:$ran" "0:links lint smoke suite " "unmapped file, no fallback, integration: full"
has "$scope" "routing.test_map" "unmapped: the scope line names the key"
g unmapped --base main $D; refused "unmapped file, no fallback, dev: the affected tests are unknown"
has "$err" "routing.test_map_fallback" "the refusal names the fallback key"; has "$err" "lib/x.js" "the refusal names the file"; has "$err" "--scope full" "the refusal names the way out"
cfg fallback 'c["routing"]["test_map_fallback"]=["spec"]'; CFG=fallback
g unmapped --base main $D; check "$rc:$(tr '\n' ' ' < .tmp/gate/tests-affected.log)" "0:ran[spec/a] ran[spec] " "unmapped file with a fallback: the wider set runs"
# a host whose commands do not select tests runs them whole at dev: nothing is unknown there
cfg whole 'c["gate"]["commands"]=[{"name":"suite","run":"echo suite"}]'; CFG=whole
g unmapped --base main $D; check "$rc:$ran" "0:suite " "no selecting command: an unmapped file does not stop the dev gate"

# ---- docs scope without a docs command
cfg nodocs 'del A[0]'; CFG=nodocs
g docs --base main $D; check "$rc" 1 "docs scope, no docs command: FAIL, never PASS"
has "$last" "GATE FAIL" "docs scope, no docs command: verdict"; has "$out" '"scopes"' "the message names the key to set"
CFG=std

# ---- selectors from file names are never shell text
g names --base main $D; check "$rc" 0 "file name with spaces, quotes, \$( ), ; and non-ASCII: the gate passes"
check "$(head -n 1 .tmp/gate/tests-affected.log)" "ran[spec/a b;\$(touch PWNED)'\"&ü.js]" "the name reaches the runner unchanged"
check "$(tail -n 1 .tmp/gate/tests-affected.log)" "ran[spec/a]" "the second selector still runs (the runner cannot eat the list)"
[ -e PWNED ] && check 1 0 "nothing was executed from the name" || check 0 0 "nothing was executed from the name"
g newline --base main $D; refused "a file name with a line break"

# ---- the gate cannot derive the scope: exit 2, never a lighter scope
mkdir -p "$T/alone" && cp "$HERE/gate.sh" "$T/alone/"; GATE=$T/alone/gate.sh
g code --base main $D; refused "route.py missing"; has "$err" "route.py" "route.py missing: named"
answer='{\"changed\": 1, \"test_scope\": \"docs\", \"stage_scope\": \"docs\", \"test_scope_reason\": \"x\", \"affected_tests\": [], \"affected_known\": true, \"unmapped\": []}'
printf 'import sys\nprint("%s")\nsys.exit(3)\n' "$answer" > "$T/alone/route.py"; g code --base main $D; refused "route.py fails after it printed a lighter scope"
printf 'print("{}")\n' > "$T/alone/route.py"; g code --base main $D; refused "route.py answers without a scope"
printf 'print("{\\"stage_scope\\": \\"none\\", \\"test_scope\\": \\"none\\", \\"changed\\": 1}")\n' > "$T/alone/route.py"; g code --base main $D; refused "route.py answers an unknown scope"
GATE=$HERE/gate.sh
g code --base no-such-ref $D; refused "unknown base"
g main --base main $D; refused "nothing changed against the base"; has "$err" "--base" "empty diff: the message names --base"
git checkout -q code; echo z > docs/loose.md
g code --base main $D --allow-dirty; refused "a derived scope on a dirty tree (its changes are not in the diff)"; rm -f docs/loose.md

# ---- usage
g code --base main; refused "--base without --stage"; has "$err" "go together" "--base without --stage: says so"
g code $D; refused "--stage without --base"; has "$err" "go together" "--stage without --base: says so"
g code --base "" $D; refused "empty --base"
g code --base main --stage review; refused "unknown stage"
g code --base main $D --scope light; refused "unknown scope"
g code --base main $D --full --scope affected; refused "--full together with another scope"; has "$err" "cannot stand next to" "--full with another scope: says so"
g code --scope affected; refused "--scope affected without a base"; has "$err" "--scope affected needs --base" "--scope without a base: says so"
# with a base, so that the only thing left to refuse is the config itself; <python> <label> <text of the refusal>
bad_cfg() { cfg bad "$1"; CFG=bad; g code --base main $D; refused "$2"; has "$err" "$3" "$2: says so"; CFG=std; }
bad_cfg 'A[0]["scopes"]=[]' "empty scopes" "must be a non-empty list"
bad_cfg 'A[0]["scopes"]="docs"' "scopes as a string" "must be a non-empty list"
bad_cfg 'A[0]["scopes"]=["docs","light"]' "unknown word in scopes" "must be a non-empty list"
bad_cfg 'A[0]["scopes"]=["docs","docs"]' "scopes named twice" "must be a non-empty list"
bad_cfg 'A[-1]["scopes"]=["full"]' "full_only together with scopes" "write only one of them"
bad_cfg 'A[2].pop("scopes")' "the selecting command without scopes [\"affected\"]" "the full suite is another command"
bad_cfg 'A[2]["scopes"]=["affected","full"]' "the selecting command in the full scope" "the full suite is another command"
bad_cfg 'c["gate"]["require_scope"]="true"' "require_scope as a string" "must be a boolean"

# ---- without --base: as before, and said so
cfg old 'c.pop("routing"); c["gate"]["commands"]=[{"name":"suite","run":"echo suite"},{"name":"smoke","run":"echo smoke","full_only":True}]'; CFG=old
g code; check "$rc:$ran" "0:suite " "old config, no --base: light runs what it ran before"
has "$out" "SKIP smoke (full only)" "old config: the full_only line is unchanged"; has "$last" " light pass=1 fail=0 skip=0 " "old config: last line"
has "$scope" "SCOPE none" "no --base: the gate says that no scope was derived"
check "$(logged scope):$(logged derived)" '"light":null' "no --base: logged as light, nothing derived"
g code --full; check "$rc:$ran" "0:smoke suite " "old config: --full without a reason still works"
check "$(logged scope):$(logged derived)" '"full":null' "--full without --base: logged, nothing derived"
CFG=std; g code; check "$rc" 2 "a selecting command without --base cannot run: usage error, no silent PASS"
cfg must 'c["gate"]["require_scope"]=True'; CFG=must
g code; refused "require_scope without --base"; has "$err" "require_scope" "the refusal names the key"
g code --full; refused "require_scope: --full without --base"
g code --base main $D; check "$rc" 0 "require_scope with --base runs"
CFG=std

# ---- the run log
g risk --base main $D
check "$(logged sha)" "\"$(git rev-parse risk)\"" "log: full sha"; check "$(logged base)" "\"$(git rev-parse main)\"" "log: base commit"
check "$(logged stage):$(logged derived):$(logged due):$(logged scope):$(logged verdict)" '"dev":"full":"affected":"affected":"PASS"' "log: stage, derived, due and run scope, verdict"
python3 -c 'import datetime,json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1]); datetime.datetime.strptime(r["ts"],"%Y-%m-%dT%H:%M:%SZ"); assert type(r["seconds"]) is int' "$LOG"; check "$?" 0 "log: time and seconds"
n=$(wc -l < "$LOG"); g code --base main; check "$(wc -l < "$LOG")" "$n" "a usage error is no run and is not logged"
git checkout -q main; git worktree add -q "$T/wt" code
bash "$HERE/gate.sh" --config "$T/cfg/std.json" --base main $D "$T/wt" >/dev/null 2>&1; check "$?" 0 "a linked worktree runs"
check "$(logged sha)" "\"$(git rev-parse code)\"" "a linked worktree writes to the shared log"
git worktree remove --force "$T/wt"
mv .git/acef "$T/kept" && echo x > .git/acef
g code --base main $D; check "$rc" 0 "a failed log write does not change the verdict"
has "$err" "gate-runs.jsonl" "a failed log write warns on stderr"; has "$last" "GATE PASS " "a failed log write: the verdict stays the last line"
cfg red 'A[1]["run"]="false"'; CFG=red; g code --base main $D; check "$rc" 1 "a failed log write: FAIL stays FAIL"

# ==== review round 1 of PR #50 (2026-12-26): the reviewer's reproductions
rm -rf .git/acef
# ---- paths reach a command as data: no sed text, no shell text, and a failed expansion is a FAIL
cfg plain 'c["gate"]["commands"]=[{"name":"lint","run":"echo lint"},{"name":"suite","run":"false","full_only":True}]'; CFG=plain
export GATE_LOG_DIR="$T/logs#1"
g code --full; check "$rc:$ran" "1:lint suite " "log folder with #: every command runs"
has "$last" "GATE FAIL " "log folder with #: a failing suite is a FAIL"; has "$last" " pass=1 fail=1 " "log folder with #: one passed, one failed"
check "$(cat "$GATE_LOG_DIR/lint.log")" "lint" "log folder with #: the command itself ran, not an empty one"
CFG=std; GATE_LOG_DIR="$T/a b#c"
g code --base main $D; check "$rc:$(cat "$GATE_LOG_DIR/tests-affected.log")" "0:ran[spec/a]" "log folder with a space and #: the selectors arrive"
GATE_LOG_DIR="$T/x\$(touch PWNED)"
g code --base main $D; check "$rc:$(cat "$GATE_LOG_DIR/tests-affected.log")" "0:ran[spec/a]" "log folder that reads like shell code: the selectors arrive"
[ -e PWNED ] && check 1 0 "nothing was executed from the path" || check 0 0 "nothing was executed from the path"
rm -f PWNED; GATE_LOG_DIR="$T/a
b"
g code --base main $D; check "$rc:$ran" "1:links lint tests-affected " "log folder with a line break: that command is a FAIL, the others run"
has "$out" "FAIL tests-affected 0s not run: {affected_tests_file} is '" "log folder with a line break: not run"; has "$out" "a line break cannot stand in a command" "log folder with a line break: says so"
unset GATE_LOG_DIR
git checkout -q main; git worktree add -q "$T/t r#e" code
cfg tree 'c["gate"]["commands"]=[{"name":"here","run":"test \"{tree}\" = \"$(pwd -P)\""}]'
out=$(bash "$HERE/gate.sh" --config "$T/cfg/tree.json" "$T/t r#e" 2>&1); check "$?" 0 "{tree} with a space and # is the tree"
git worktree remove --force "$T/t r#e"

# ---- the path table (review round 2, P1): whatever really ran on main runs the same, and a red command is never PASS
# Each form of a command runs twice: "see" prints what it was given, "red" is the same command and always fails. In a row,
# one sign per form: y = the command got the path itself, - = it got something else or did not run, P = the red one passed.
# The second column is main (50a11656da), measured by this same loop: TABLE_GATE=<file with that gate.sh> bash <this file>.
printf '#!/bin/sh\n[ "$1" != -c ] || shift\nfor a in "$@"; do printf "got[%%s]" "$a"; done\n' > "$T/cfg/see"
printf '#!/bin/sh\nexit 1\n' > "$T/cfg/red"; chmod +x "$T/cfg/see" "$T/cfg/red"
python3 - "$T/cfg" <<'PY'
import json, sys
FORMS = ["P {tree}", 'P "{tree}"', "P '{tree}'",                                          # bare, double quotes, single quotes
         'bash -c "P {tree}"', "bash -c \"P '{tree}'\"", 'bash -c "P \\"{tree}\\""',        # a script in double quotes: bare, '', "" in it
         "bash -c 'P {tree}'", "bash -euo pipefail -c 'P \"{tree}\"'",                      # a script in single quotes: bare, "" in it
         "bash -c 'P \"$1\"' _ \"{tree}\"", 'eval :; sh P -c "{tree}"',                       # an argument next to a script, and a -c of another program
         'if true; then eval "P {tree}"; fi', 'x="$(P "{tree}")" && printf %s "$x"', 'x=`P "{tree}"` && printf %s "$x"', 'x="${E:-{tree}/y}" && P "${x%/y}"']
json.dump({"gate": {"commands": [{"name": f"{p}-{i}", "run": f.replace("P", f"{sys.argv[1]}/{p}")}
                                 for i, f in enumerate(FORMS) for p in ("see", "red")]}}, open(sys.argv[1] + "/forms.json", "w"))
PY
row() { # <path name>
    git worktree add -q "$T/$1" code; bash "${TABLE_GATE:-$HERE/gate.sh}" --config "$T/cfg/forms.json" "$T/$1" > "$T/row.out" 2>&1
    python3 - "$T/row.out" "$T/$1" <<'PY'
import os, sys
out, tree, i = open(sys.argv[1], encoding="utf-8", errors="replace").read(), sys.argv[2], 0
while f" see-{i} " in out:
    log = os.path.join(tree, ".tmp/gate", f"see-{i}.log")
    seen = open(log, encoding="utf-8", errors="replace").read() if os.path.exists(log) else ""
    print("P" if f"PASS red-{i} " in out else "y" if seen == f"got[{tree}]" and f"PASS see-{i} " in out else "-", end="")
    i += 1
PY
    [ ! -e "$T/$1/PWNED" ] || printf ' and a part of the path was executed'
    git worktree remove --force "$T/$1"
}
git checkout -q main
while IFS=: read -r p main; do
    check "$(row "$p")" "yyyyyyyyyyyyyy" "path table, $p (main: $main)"
done <<'EOP'
plain:yyyyyyyyyyyyyy
a b:-yy-yy-yyy-yyy
a(b):-yy-yy-yyy-yyy
a&b:--------------
a&true:--------------
a;true:PyyPyyPyyyPyyy
a#b:PPPPPPPPPPPPPP
a #b:PPPPPPPPPPPPPP
a'b:-y---y--yy-yy-
a"b:--y-----------
a$b:--y-----------
a\b:--------------
öç:yyyyyyyyyyyyyy
a*[b]{c,d}|true:PyyPyyPyyyPyy-
$(touch PWNED)`touch PWNED`'";true #\:PPPPPPPPPPPPPP
EOP
# syntax in which it is easy to lose the quotes: the path arrives, or the gate says that it cannot tell; never a guess
# (the bash 3.2 of macOS cannot read "$(case ...)" at all, so dash runs that one where it exists)
python3 - "$T/cfg" "$(command -v dash || echo bash)" <<'PY'
import json, sys
RUNS = [("comment", "x=`true # it's`; P {tree}"), ("comment-end", "P {tree} # it's {tree}"), ("case", sys.argv[2] + """ -c 'x="$(case a in a) P {tree};; esac)" && printf %s "$x"'"""),
        ("backtick", 'x="`P \\"{tree}\\"`" && printf %s "$x"'), ("trap", 'trap "P {tree} || exit 1" EXIT'), ("redirect", "bash 2>&1 -c 2>/dev/null 'P {tree}'"),
        ("ansi-plain", "printf '' $'\\\\n'; P {tree}"), ("ansi", "printf '' $'it\\'s'; P {tree}"), ("slash", "P \\{tree}"), ("eval-joined", 'eval "P \\"" {tree} "\\""')]
json.dump({"gate": {"commands": [{"name": f"{p}-{n}", "run": r.replace("P", f"{sys.argv[1]}/{p}")} for n, r in RUNS for p in ("see", "red")]
                                + [{"name": "names-a-shell", "run": 'echo bash -c "{tree}"'}]}}, open(sys.argv[1] + "/syntax.json", "w"))
PY
for p in 'a;true' 'a b' 'a"b;true #'; do
    git worktree add -q "$T/$p" code; out=$(bash "$HERE/gate.sh" --config "$T/cfg/syntax.json" "$T/$p" 2>&1)
    check "$(printf '%s\n' "$out" | grep -c '^PASS red-')" 0 "syntax, path $p: no failing command passes"
    for n in comment comment-end case backtick trap redirect ansi-plain; do
        check "$(cat "$T/$p/.tmp/gate/see-$n.log")" "got[$T/$p]" "syntax, path $p: $n gets the path"; done
    has "$out" "FAIL see-ansi 0s not run: the path has a character with a meaning to the shell, and the gate cannot tell how the shell reads it here (\$'...')" "syntax, path $p: \$'...' is refused"
    has "$out" "FAIL see-slash 0s not run: the path has a character with a meaning to the shell, and the gate cannot tell how the shell reads it here (a backslash before it)" "syntax, path $p: a backslash before the placeholder is refused"
    has "$out" "FAIL see-eval-joined 0s not run: the path has a character with a meaning to the shell, and the gate cannot tell how the shell reads it here (a quote or a bracket stays open)" "syntax, path $p: quotes over two arguments of eval are refused"
    check "$(cat "$T/$p/.tmp/gate/names-a-shell.log")" "bash -c $T/$p" "syntax, path $p: a command that only names a shell gets the path"
    git worktree remove --force "$T/$p"
done
git worktree add -q "$T/plain" code; out=$(bash "$HERE/gate.sh" --config "$T/cfg/syntax.json" "$T/plain" 2>&1); hasnt "$out" "not run" "syntax, ordinary path: nothing is refused"
git worktree remove --force "$T/plain"
cfg torn 'c["gate"]["commands"]=[{"name":"torn","run":"bash -c \"echo {tree} {tr\"ee}"}]'
git worktree add -q "$T/a b" code; out=$(bash "$HERE/gate.sh" --config "$T/cfg/torn.json" "$T/a b" 2>&1); check "$?" 1 "a script with a placeholder in pieces: FAIL"
has "$out" "the gate cannot tell how the shell reads it here (a placeholder in pieces)" "a script with a placeholder in pieces: says so"; git worktree remove --force "$T/a b"
# the reviewer's case, word for word
cfg quoted 'c["gate"]["commands"]=[{"name":"here","run":"test -d \"{tree}\" && echo here"},{"name":"extra","run":"echo extra","full_only":True}]'
git worktree add -q "$T/a(b)" code
out=$(bash "$HERE/gate.sh" --config "$T/cfg/quoted.json" "$T/a(b)" 2>&1); check "$?" 0 "a quoted path with a bracket: light gate passes"
has "$out" " light pass=1 fail=0 " "a quoted path with a bracket: one pass"; check "$(cat "$T/a(b)/.tmp/gate/here.log")" "here" "a quoted path with a bracket: the command ran"
out=$(bash "$HERE/gate.sh" --config "$T/cfg/quoted.json" --full "$T/a(b)" 2>&1); check "$?" 0 "a quoted path with a bracket: full gate passes"
has "$out" " full pass=2 fail=0 " "a quoted path with a bracket: two passes"
git worktree remove --force "$T/a(b)"

# ---- two gates at once in one tree: each reads its own scope and its own selectors
# hold <name>: says that it is there (<name>.on) and waits, at most 20 s, until the other run is over (<name>.off)
printf '#!/bin/sh\n: > "$1.on"; i=0; while [ ! -e "$1.off" ] && [ $i -lt 200 ]; do sleep 0.1; i=$((i+1)); done\n' > "$T/cfg/hold"; chmod +x "$T/cfg/hold"
until_on() { # <name> <label>: waits for the run $pid to reach its hold, no longer than it lives
    while [ ! -e "$1.on" ] && kill -0 "$pid" 2>/dev/null; do sleep 0.1; done; [ -e "$1.on" ]; check "$?" 0 "$2: the first run is under way"; }
br both; echo y > src/a/x.js; git add -A; git commit -qm one; mkdir -p src/b; echo y > src/b/x.js; done_br two
br pay-then-docs; mkdir -p src/pay; echo y > src/pay/x.js; git add -A; git commit -qm one; echo y > docs/a.md; done_br two
cfg one 'A[2].update(name="first", run="'"$T/cfg/hold $T/one"'; cat \"{affected_tests_file}\"")'
cfg two 'A[2].update(name="second", run="cat \"{affected_tests_file}\"")'
git checkout -q both; rm -rf .tmp/gate
bash "$HERE/gate.sh" --config "$T/cfg/one.json" --base main $D "$T/repo" > "$T/one.out" 2>&1 & pid=$!
until_on "$T/one" "two gates"
bash "$HERE/gate.sh" --config "$T/cfg/two.json" --base HEAD^ $D "$T/repo" > "$T/two.out" 2>&1; check "$?" 0 "two gates: the second one passes"
: > "$T/one.off"; wait "$pid"; check "$?" 0 "two gates: the first one passes"
check "$(tr '\n' ' ' < .tmp/gate/first.log)" "spec/a spec/b " "two gates: the first reads its own selectors"
check "$(tr '\n' ' ' < .tmp/gate/second.log)" "spec/b " "two gates: the second reads its own selectors"
check "$(ls .tmp/gate | grep -v '\.log$')" "" "only the command logs stay; the selector file is removed at the end"
g unmapped --base main $D; check "$rc:$(ls .tmp/gate | grep -v '\.log$')" "2:" "a refused run leaves no selector file either"
mkdir -p "$T/slow"; cp "$HERE/gate.sh" "$T/slow/"
cat > "$T/slow/route.py" <<PY
import os, subprocess, sys
r = subprocess.run([sys.executable, "-I", "$HERE/route.py"] + sys.argv[1:], stdout=subprocess.PIPE)
sys.stdout.buffer.write(r.stdout); sys.stdout.flush()
if os.environ.get("HOLD"):
    subprocess.run(["$T/cfg/hold", os.environ["HOLD"]])
sys.exit(r.returncode)
PY
git checkout -q pay-then-docs
HOLD=$T/ask bash "$T/slow/gate.sh" --config "$T/cfg/std.json" --base main $I "$T/repo" > "$T/ask.out" 2>&1 & pid=$!
until_on "$T/ask" "two answers"
bash "$T/slow/gate.sh" --config "$T/cfg/std.json" --base HEAD^ $I "$T/repo" > "$T/two.out" 2>&1
has "$(cat "$T/two.out")" "SCOPE docs stage=integration" "two answers: the second run is about documents only"
: > "$T/ask.off"; wait "$pid"
has "$(cat "$T/ask.out")" "SCOPE full stage=integration derived=full" "two answers: the first run keeps its own scope"
has "$(cat "$T/ask.out")" "PASS suite " "two answers: the first run runs the full suite"

# ---- a deleted file keeps its map entry, also next to other changes
br gone-helper; git rm -q spec/support/base.js; echo y > src/a/x.js; done_br gone-helper
cfg helper 'c["routing"]["test_map"].append({"paths":"^spec/support/","tests":["spec"]})'; CFG=helper
g gone-helper --base main $I; check "$rc:$(tr '\n' ' ' < .tmp/gate/tests-affected.log)" "0:ran[spec] ran[spec/a] " "deleted helper next to code: its map entry counts"
CFG=std; g gone-helper --base main $I; has "$scope" "SCOPE full" "deleted helper without a map entry or a fallback: full"

# ---- documents that hide risk
br pay-txt; mkdir -p src/pay; echo y > src/pay/config.txt; done_br pay-txt
br pay-md; mkdir -p src/pay; echo y > src/pay/README.md; done_br pay-md
br submodule; mkdir -p docs/mod; git update-index --add --cacheinfo "160000,$(git rev-parse main),docs/mod"; done_br submodule
g pay-txt --base main $I; has "$scope" "SCOPE full stage=integration derived=full" "a .txt on a risk path is no document"; has "$scope" "risk fact: money" "a .txt on a risk path: the reason"
g pay-md --base main $I; has "$scope" "SCOPE docs " "an .md file about payments stays a document"
g submodule --base main $I; has "$scope" "SCOPE full " "a submodule under docs/ is no document"

# ---- a change that touches what decides the scope: full, and the gate says so
# the host has a fallback, so that an unmapped script or config is no reason for "full" by itself
cfg host 'c["routing"]["test_map_fallback"]=["spec"]'
br host; mkdir -p scripts; cp "$HERE/gate.sh" "$HERE/route.py" scripts/; cp "$T/cfg/host.json" slice-method.json; cp "$T/cfg/profile.json" .; done_br host
on_host() { git checkout -q -b "$1" host; mkdir -p src/pay; }
edit() { python3 -c 'import sys; p,a,b=sys.argv[1:]; s=open(p,encoding="utf-8").read(); assert a in s, a; open(p,"w",encoding="utf-8").write(s.replace(a,b,1))' "$@"; }
on_host own-config; echo y > src/pay/z; edit slice-method.json '(^|/)pay/' '^other/'; done_br own-config
on_host own-profile; echo y > src/a/x.js; edit profile.json '"placeholders"' '"routing": {"native_max_files": 9}, "placeholders"'; done_br own-profile
on_host own-route; echo y > src/pay/z; edit scripts/route.py '"TAM": "full"' '"TAM": "docs"'; done_br own-route
on_host own-blind; echo y > src/pay/z; edit scripts/route.py '"TAM": "full"' '"TAM": "docs"'; edit scripts/route.py '    elif own:' '    elif False:'; done_br own-blind
on_host own-gate; echo y > src/a/x.js; echo '# x' >> scripts/gate.sh; done_br own-gate
on_host own-suite; echo y > src/a/x.js; edit slice-method.json '"echo suite"' '"true"'; done_br own-suite
on_host own-nothing; echo y > src/a/x.js; done_br own-nothing
CFG=../repo/slice-method; GATE=$T/repo/scripts/gate.sh
for c in config:slice-method.json profile:profile.json route:scripts/route.py gate:scripts/gate.sh; do
    g "own-${c%%:*}" --base host $I; check "$rc:$ran" "0:links lint smoke suite " "the diff changes ${c#*:}: the full suite"
    has "$scope" "derived=full" "the diff changes ${c#*:}: derived full"; has "$scope" "changes '${c#*:}', which decides the test scope" "the diff changes ${c#*:}: the reason names it"
done
# a router that no longer looks at itself: the gate does
g own-blind --base host $I; check "$rc:$ran" "0:links lint smoke suite " "a changed route.py that calls a risk docs: the full suite all the same"
has "$scope" "derived=full" "a changed route.py that calls a risk docs: derived full"; has "$scope" "changes 'scripts/route.py', which decides" "a changed route.py that calls a risk docs: the reason"
g own-blind --base host $D; check "$rc:$ran" "0:links lint tests-affected " "a changed route.py that calls a risk docs, at dev: the affected tests"
g own-profile --base host $D; check "$rc:$ran" "0:links lint tests-affected " "a changed profile at dev: at most the affected tests are owed"
has "$scope" "SCOPE affected stage=dev derived=full" "a changed profile at dev: the derived scope stays full"
g own-nothing --base host $I; has "$scope" "SCOPE affected " "the diff touches none of them: affected"
git checkout -q host; git worktree add -q "$T/hw" own-gate
out=$(bash "$T/repo/scripts/gate.sh" --base host $I "$T/hw" 2>&1); has "$out" "changes 'scripts/gate.sh', which decides" "a gate started from another checkout of the host sees it too"
git -C "$T/hw" checkout -q --detach own-profile
out=$(bash "$T/repo/scripts/gate.sh" --config "$T/repo/slice-method.json" --base host $I "$T/hw" 2>&1); has "$out" "changes 'profile.json', which decides" "a config and profile read from another checkout of the host too"
# gate and config of the merge target: a change that empties its own suite is measured by the suite it takes out
git -C "$T/hw" checkout -q --detach own-suite
out=$(bash "$T/repo/scripts/gate.sh" --config "$T/repo/slice-method.json" --base host $I "$T/hw" 2>&1); check "$?" 0 "gate and config of the merge target: runs"
check "$(cat "$T/hw/.tmp/gate/suite.log")" "suite" "gate and config of the merge target: the old suite runs"
has "$out" "changes 'slice-method.json', which decides" "gate and config of the merge target: full, for the changed config"
git worktree remove --force "$T/hw"; git checkout -q main
CFG=std; GATE=$HERE/gate.sh

# ---- an option given twice is a usage error, not "the last one wins"
br pay-first; mkdir -p src/pay; echo y > src/pay/x.js; git add -A; git commit -qm one; git tag pay-tag; echo y > docs/a.md; done_br two
twice() { g pay-first --base main $I "$@"; refused "twice: $1"; has "$err" "$1 is given twice" "twice: $1: says so"; }
twice --base pay-tag; twice --stage dev; twice --scope full --scope affected; twice --reason "one two" --reason "three four"
twice --full --full; twice --allow-dirty --allow-dirty; twice --config "$T/cfg/std.json"; twice --profile "$T/cfg/profile.json" --profile "$T/cfg/profile.json"

# ---- what the gate says about more than what is due
g unmapped --base main $D; refused "dev, unknown affected tests"
has "$err" "add a routing.test_map entry for" "the refusal names the map entry"; has "${err%%--scope full*}" "routing.test_map_fallback" "the refusal names map and fallback before the full run"
has "$err" "is counted" "the refusal says that a full run by choice is counted"
g risk --base main $D --full --reason "check batch"; check "$rc:$ran" "0:links lint smoke suite " "dev, a full run with a written reason: runs (owner decision: more needs a reason)"
check "$(logged due):$(logged scope):$(logged reason)" '"affected":"full":"check batch"' "dev, a full run with a reason: logged as more than what was due"
g code --base main $I --full --reason "a b c"; refused "single letters are no words"; has "$err" "two words of two or more letters" "the refusal says what is checked"
g code --base main $I --full --reason "TODO TODO"; check "$rc" 0 "only the form of a reason is checked: TODO TODO passes, and the texts say so"

# ---- a full run counts when a command of the full scope started
cfg port 'A[3]["run"]="echo {port}"; A.pop()'; CFG=port
g code --base main $I --full --reason "check batch"; check "$rc:$ran" "3:links lint " "the suite needs GATE_PORT: skipped, INCOMPLETE"
check "$(logged scope):$(logged full_started)" '"full":false' "a skipped suite did not start"
export GATE_PORT=41001; g code --base main $I --full --reason "check batch"; unset GATE_PORT
check "$rc:$(logged full_started)" "0:true" "the suite ran: started"
cfg redsuite 'A[3]["run"]="false"; A.pop()'; CFG=redsuite; g code --base main $I --full --reason "check batch"
check "$rc:$(logged full_started)" "1:true" "a suite that fails did start"
CFG=whole; g code --full; check "$(logged full_started)" "true" "no command for the full scope alone: any command that started counts"
g code; check "$(logged full_started)" "false" "the same commands in a light run: no full run"
CFG=std; g code --base main $D; check "$(logged full_started)" "false" "an affected run started no full suite"

# ---- a command that never started (review round 2, P2): its log cannot be opened, or the tree cannot be entered
cfg blocked 'c["gate"]["commands"]=[{"name":"suite","run":"touch .tmp/actually-started","full_only":True}]'; CFG=blocked
git checkout -q code; rm -rf .tmp; mkdir -p .tmp/gate; echo "output of an earlier run" > .tmp/gate/suite.log
blocked() { # <label>
    check "$rc:$(logged due):$(logged scope):$(logged full_started)" '1:"affected":"full":false' "$1: FAIL, and no full run is counted"
    [ -e .tmp/actually-started ]; check "$?" 1 "$1: the command did not run"
    has "$out" "FAIL suite 0s not run: cannot write $T/repo/.tmp/gate/suite.log" "$1: says so"
    hasnt "$out" "output of an earlier run" "$1: prints nothing of an earlier run"; }
chmod 444 .tmp/gate/suite.log
g code --base main $I --full --reason "check batch"; blocked "log that cannot be written"
cfg blocked 'c["gate"]["commands"]=[{"name":"suite","run":"test -d \"{tree}\" && touch .tmp/actually-started","full_only":True}]'
g code --base main $I --full --reason "check batch"; blocked "log that cannot be written, command with {tree}"
rm -rf .tmp; git checkout -q main; git worktree add -q "$T/away" code
cfg away 'c["gate"]["commands"]=[{"name":"move","run":"mv \"{tree}\" \"{tree}.x\""},{"name":"suite","run":"touch \"'"$T"'/actually-started\"","full_only":True}]'
mkdir "$T/away-logs"; echo "output of an earlier run" > "$T/away-logs/suite.log"
out=$(GATE_LOG_DIR="$T/away-logs" bash "$HERE/gate.sh" --config "$T/cfg/away.json" --full "$T/away" 2>/dev/null); check "$?" 1 "tree that is gone: FAIL"
[ -e "$T/actually-started" ]; check "$?" 1 "tree that is gone: the command did not run"
has "$out" "FAIL suite 0s not run: cannot enter $T/away" "tree that is gone: says so"; hasnt "$out" "output of an earlier run" "tree that is gone: prints nothing of an earlier run"
mv "$T/away.x" "$T/away"; git worktree remove --force "$T/away"

# ---- a fallback that the diff deletes selects nothing (review round 2, P2)
br gone-fallback; git rm -q spec/support/base.js; mkdir -p lib; echo y > lib/x.js; echo y > src/a/x.js; done_br gone-fallback
cfg gone1 'c["routing"]["test_map_fallback"]=["spec/support/base.js"]'; CFG=gone1
g gone-fallback --base main $I; check "$rc:$ran" "0:links lint smoke suite " "the only fallback is deleted: full"
has "$scope" "derived=full" "the only fallback is deleted: derived full"; has "$scope" "every routing.test_map_fallback entry is deleted by the diff" "the only fallback is deleted: the reason"
g gone-fallback --base main $D; refused "the only fallback is deleted, dev"; has "$err" "a routing.test_map_fallback that this diff does not delete" "the only fallback is deleted, dev: the refusal fits"
cfg gone2 'c["routing"]["test_map_fallback"]=["spec/support/base.js","spec"]'; CFG=gone2
g gone-fallback --base main $I; check "$rc:$(tr '\n' ' ' < .tmp/gate/tests-affected.log)" "0:ran[spec/a] ran[spec] " "one of two fallbacks is deleted: the other one runs, the deleted one is no selector"
CFG=std

# ---- every shipped example config, as it is (only the commands behind the {{placeholders}} are echoes): a host that copies it
# must not be stopped by its own config
rm -rf .git/acef; CFG=example; GATE=$HERE/gate.sh; n=0
for ex in "$ROOT"/docs/slice-lane/examples/slice-method.example.json "$ROOT"/stacks/*/examples/slice-method.example.json; do
    [ -f "$ex" ] || continue
    n=$((n+1)); name=${ex#"$ROOT"/}
    python3 - "$ex" "$(dirname "$ex")/../profile.json" "$T/cfg" <<'PY'
import json, os, re, sys
ex, prof, out = sys.argv[1:]
text = open(ex, encoding="utf-8").read()
p = json.load(open(prof, encoding="utf-8")) if os.path.exists(prof) else {"stack": "t", "profile_version": "1.0.0"}
p["placeholders"] = {k: "echo " + k for k in re.findall(r"\{\{([a-z_]+)\}\}", text)}
json.dump(p, open(out + "/example-profile.json", "w"))
c = json.loads(text); c["stack_profile"] = "example-profile.json"
json.dump(c, open(out + "/example.json", "w"))
PY
    g unmapped --base main $D; check "$rc" 0 "$name: a code diff passes at dev"; has "$ran" "affected" "$name: the affected tests ran"
    g docs --base main $D; check "$rc" 0 "$name: a docs diff passes at dev"; hasnt "$ran" "affected" "$name: a docs diff runs no test"
    g code; refused "$name: a call without --base"
done
[ "$n" -ge 1 ]; check "$?" 0 "at least one example was run"
echo "test-gate-scope: ok=$ok fail=$bad"; [ "$bad" -eq 0 ]
