#!/bin/bash
# Self-test for tour.py stage (owner decision 2026-12-23; method/SLICE_LANE.md step 3c). Every FAIL case starts from the
# valid record, breaks one rule, and asserts exit 1 AND that rule's reason, so removing a rule turns its case red.
#   OK  a complete report passes: every verdict kind, an open row with a backlog id, several ledger tables, other tables
#   H   a host without a case list: its normal gate (light and --full) is unchanged; the promotion check itself stops
#   L   the case list: missing, empty, a line with a "|" outside an ID table, a row without an id, an id twice
#   R   the report: missing, or the same file as the case list
#   D   "Tour date:": exactly one line, a real YYYY-MM-DD day, not in the future, at most 7 days old (day 7 passes)
#   V   verdicts: PASS and FAIL P1..P4 alone; every other cell needs a backlog id
#   I   ids: a listed case without a row, a row twice, a row cut off from its table, an id the list does not have
#   X   the inputs of the independent review of PR #44: listed cases that disappeared, table boundaries, backlog ids
#   U   usage and unreadable config exit 2; --review belongs to "check"
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd -P)    # scripts/slice
T=$(mktemp -d "${TMPDIR:-/tmp}/sm-stage.XXXXXX"); trap 'rm -rf "$T"' EXIT
ok=0; bad=0
check() { if [ "$1" = "$2" ]; then echo "ok   $3"; ok=$((ok+1)); else echo "FAIL $3 (got $1, want $2)"; bad=$((bad+1)); fi; }
has() { if printf '%s\n' "$1" | grep -qF -- "$2"; then check 1 1 "$3"; else check 0 1 "$3"; printf '%s\n' "$1" | sed 's/^/     | /'; fi; }
hasnt() { printf '%s\n' "$1" | grep -qiF -- "$2" && check 1 0 "$3" || check 0 0 "$3"; }
stage() { python3 -I "$HERE/tour.py" stage "$@" 2>&1; }
day() { python3 -I -c 'import datetime, sys; print(datetime.date.today() - datetime.timedelta(days=int(sys.argv[1])))' "$1"; }
edit() { python3 -I - "$@" <<'PY'
import sys
path, old, new = sys.argv[1:4]
s = open(path, encoding="utf-8").read()
assert s.count(old) == 1, f"fixture edit: {old!r} occurs {s.count(old)} times in {path}"
open(path, "w", encoding="utf-8").write(s.replace(old, new.replace("\\n", "\n")))
PY
}
fails() { # <label> <reason>: the current fixture exits 1, names the reason, and that is the only cause
    local out rc n
    out=$(stage "$RP"); rc=$?
    check "$rc" 1 "$1 -> FAIL"; has "$out" "FAIL: $2" "$1: names the reason"
    n=$(printf '%s\n' "$out" | grep -c '^FAIL: '); check "$n" 1 "$1: one FAIL line, one cause"
    has "$out" "STAGE-TOUR FAIL" "$1: summary line"
}

R="$T/repo"; mkdir -p "$R/docs/evidence" && cd "$R" && git init -q -b main && git config user.email t@t && git config user.name t
CL=docs/tour-cases.md; RP=docs/evidence/stage-tour.md
GATE='"gate": { "commands": [ { "name": "one", "run": "true" }, { "name": "two", "run": "true", "full_only": true } ] }'
config() { printf '{ "method_version": "0.1.0", "project": "t", "slices_dir": "docs/slices", %s%s }\n' "${1:-}" "$GATE" > slice-method.json; }
fresh() {
config "\"stage_tour_cases\": \"$CL\", "
cat > "$CL" <<'MD'
# Stage tour cases

| ID | Persona | Goal |
|---|---|---|
| S-1 | manager | send an offer |
| S-2 | member | book a room \| desk |
| S-3 | member | pay by card |

## Second group

| ID | Goal |
|---|---|
| S-4 | change the logo |
| S-5 | cancel a booking |

<!-- not listed yet:
| S-97 | in a comment |
-->
```
| S-98 | in a fence |
```
MD
cat > "$RP" <<MD
GÖREV: TAMAMLANDI
FINDINGS: 1
Mode: outcome
Tour date: $(day 1)

| id | önem | yer |
|---|---|---|
| T1 | low | list |

## Cases A

| ID | Pri | Verdict | Done | Seen |
|---|---|---|---|---|
| S-1 | P0 | PASS | sent it \| twice | arrived |
| S-2 | P1 | **FAIL P3** | booked | the button is cut off |
| S-3 | P0 | EXTERNAL — the bank's own sandbox page, by a person on the test server · backlog W-13 | all steps before it | form opens |

## Cases B

| ID | Verdict | Seen |
|---|---|---|
| S-4 | CASE-WRONG — decision D-4: archived, not deleted · backlog [W-14](https://example.test/14) | archive button |
| S-5 | backlog W-12 | not walked |

\`\`\`
| ID | Verdict |
|---|---|
| S-1 | PASS |
\`\`\`

<!-- | S-1 | PASS | an older row -->

    | S-1 | PASS |

## Case text to change

| Case | Decision |
|---|---|
| S-4 | D-4 |
MD
}

# ---- OK ----
fresh; out=$(stage "$RP"); check "$?" 0 "OK1 a complete report passes"
has "$out" "STAGE-TOUR PASS" "OK1 summary line"
has "$out" "5 listed case(s): PASS 1 · FAIL 1 · CASE-WRONG 1 · EXTERNAL 1 · backlog 1" "OK1 prints the counts, open rows included"
fresh; mv "$RP" "$T/outside.md"; stage "$T/outside.md" >/dev/null; check "$?" 0 "OK2 a report outside the tree is read (the case list comes from the tree)"
fresh; (cd "$T" && stage "$R/$RP" --repo "$R" >/dev/null); check "$?" 0 "OK3 --repo from another directory"
fresh; edit "$RP" "| S-1 | P0 | PASS |" "| S-1 | P0 | pass |"
stage "$RP" >/dev/null; check "$?" 0 "OK4 letter case of a verdict does not matter"

# ---- H host without configuration ----
fresh; config; rm "$CL" "$RP"; printf '.tmp/\n' > .gitignore; git add -A && git commit -qm unconfigured
out=$(bash "$HERE/gate.sh" "$R"); check "$?" 0 "H1 no case list configured: the light gate passes"; hasnt "$out" "tour" "H1 the gate does not mention the tour"
out=$(bash "$HERE/gate.sh" --full "$R"); check "$?" 0 "H2 no case list configured: the full gate passes"; hasnt "$out" "tour" "H2 the full gate does not mention the tour"
fresh; rm "$RP"; git add -A && git commit -qm configured
bash "$HERE/gate.sh" "$R" >/dev/null; check "$?" 0 "H3 configured, but no tour yet: the normal slice gate still passes"
fresh; config; fails "H4 promotion check without a configured case list" "no stage tour case list configured"
fresh; rm slice-method.json; fails "H5 promotion check without slice-method.json" "no stage tour case list configured"
fresh; config '"stage_tour_cases": "<path>", '; fails "H6 a placeholder path" "no stage tour case list configured"
fresh; config '"stage_tour_cases": ["docs/tour-cases.md"], '; fails "H7 a path that is not a string" "no stage tour case list configured"

# ---- L the case list ----
fresh; rm "$CL"; fails "L1 case list file missing" "case list missing: $CL"
fresh; printf '# Stage tour cases\n\n| Case | Goal |\n|---|---|\n| S-1 | x |\n' > "$CL"; fails "L2 case list without an ID table" "case list has 3 line(s) with a \"|\" outside an ID table: '| Case | Goal |', '|---|---|', '| S-1 | x |'"
fresh; : > "$CL"; fails "L3 case list file empty" "case list is empty: $CL"
fresh; printf '| ID | Goal |\n|---|---|\n' > "$CL"; fails "L3b an ID table without a row" "case list is empty: $CL"
fresh; edit "$CL" "| S-5 | cancel a booking |" "| S-5 | cancel a booking |\n|  | archive a person |"; fails "L4 a listed case without an id" "case list has 1 row(s) without an id"
fresh; edit "$CL" "| S-5 | cancel a booking |" "| S-5 | cancel a booking |\n| S-1 | again |"; fails "L5 an id twice in the case list" "case list names an id twice: S-1"
loose() { fails "$1" "case list has $2 line(s) with a \"|\" outside an ID table: $3"; }
fresh; edit "$CL" "| S-5 | cancel a booking |" "| S-5 | cancel a booking |\n S-6 | a row without the leading pipe |"; loose "L6 a listed row without its leading pipe" 1 "'S-6 | a row without the leading pipe |'"
fresh; edit "$CL" "| S-3 | member | pay by card |" "\n| S-3 | member | pay by card |"; sed -i.bak '/^| S-3 /d' "$RP"; loose "L7 a listed row after a blank line" 1 "'| S-3 | member | pay by card |'"
fresh; edit "$CL" "| S-5 | cancel a booking |" "| S-5 | cancel a booking |\n\n    | S-6 | indented |"; loose "L8 a listed row indented by four spaces" 1 "'| S-6 | indented |'"
fresh; printf '\n| Term | Meaning |\n|---|---|\n' >> "$CL"; loose "L9 another table in the case list" 2 "'| Term | Meaning |'"
fresh; printf '\n| ID | Goal |\n|---|\n| S-6 | x |\n' >> "$CL"; loose "L10 a separator with fewer cells than its ID header" 3 "'| ID | Goal |', '|---|', '| S-6 | x |'"

# ---- R the report ----
fresh; rm "$RP"; fails "R1 report missing" "report missing: $RP"
fresh; : > "$RP"; out=$(stage "$RP"); check "$?" 1 "R2 empty report -> FAIL"; has "$out" "FAIL: the report needs exactly one Tour date line" "R2 names the date"
has "$out" "FAIL: 5 listed case(s) without a verdict or backlog id: S-1, S-2, S-3, S-4, S-5" "R2 names every open case"
fresh; config "\"stage_tour_cases\": \"$RP\", "; fails "R3 the report used as its own case list" "the case list is the report itself"

# ---- D the date ----
fresh; edit "$RP" "Tour date: $(day 1)" "Tour date: $(day 7)"; stage "$RP" >/dev/null; check "$?" 0 "D1 day 7 passes"
fresh; edit "$RP" "Tour date: $(day 1)" "Tour date: $(day 0)"; stage "$RP" >/dev/null; check "$?" 0 "D2 today passes"
fresh; edit "$RP" "Tour date: $(day 1)" "Tour date: $(day 8)"; fails "D3 day 8" "the tour is 8 days old"
fresh; edit "$RP" "Tour date: $(day 1)" "Tour date: $(day -1)"; fails "D4 a date in the future" "Tour date is in the future"
fresh; edit "$RP" "Tour date: $(day 1)" "Tour date: 23 December 2026"; fails "D5 a date in another form" "Tour date is not a YYYY-MM-DD day"
fresh; edit "$RP" "Tour date: $(day 1)" "Tour date: 2026-02-30"; fails "D6 a day that does not exist" "Tour date is not a YYYY-MM-DD day"
fresh; sed -i.bak '/^Tour date:/d' "$RP"; fails "D7 no Tour date line" "the report needs exactly one Tour date line, it has 0"
fresh; printf '\nTour date: %s\n' "$(day 20)" >> "$RP"; fails "D8 two Tour date lines (an older tour's rows taken over)" "the report needs exactly one Tour date line, it has 2"
fresh; touch -t 202001010000 "$RP"; stage "$RP" >/dev/null; check "$?" 0 "D9 the file's own time does not matter"

# ---- V verdicts ----
bad_verdict() { # <label> <verdict cell>: S-1's PASS becomes this
    fresh; edit "$RP" "| S-1 | P0 | PASS |" "| S-1 | P0 | $2 |"
    fails "$1" "S-1 has no valid verdict: "
}
bad_verdict "V1 'no fixture' as a verdict" "no fixture"
bad_verdict "V2 'shared data' as a verdict" "shared data"
bad_verdict "V3 'not enough time' as a verdict" "not enough time"
bad_verdict "V4 an empty verdict" ""
bad_verdict "V5 an unfilled placeholder" "<verdict>"
bad_verdict "V6 PASS with a restriction" "PASS (form opened, not saved)"
bad_verdict "V7 FAIL without a severity" "FAIL"
bad_verdict "V8 INCOMPLETE" "INCOMPLETE"
bad_verdict "V9 EXTERNAL alone" "EXTERNAL"
bad_verdict "V10 CASE-WRONG with a decision, no backlog id" "CASE-WRONG — decision D-42"
bad_verdict "V11 a backlog id without the word backlog" "EXTERNAL — W-12"
bad_verdict "V12 backlog without an id" "backlog"
bad_verdict "V13 backlog with a word that is no id" "backlog later"
bad_verdict "V14 a link whose text is a placeholder" "backlog [TBD](https://example.test/12)"
bad_verdict "V15 an id that is half a placeholder" "backlog W-1<n>"
fresh; edit "$RP" "| S-1 | P0 | PASS |" "| S-1 | P0 | PASS, not saved · backlog W-12 |"; out=$(stage "$RP"); check "$?" 0 "V16 any other text counts with a backlog id"
has "$out" "PASS 0 · FAIL 1 · CASE-WRONG 1 · EXTERNAL 1 · backlog 2" "V16 as an open row, not as a PASS"
fresh; edit "$RP" "| S-1 | P0 | PASS |" "| S-1 | P0 | FAIL P2 · backlog W-12 |"; out=$(stage "$RP"); check "$?" 0 "V17 a FAIL may name its backlog id"; has "$out" "FAIL 2 ·" "V17 and stays a FAIL in the counts"

# ---- I ids ----
fresh; sed -i.bak '/^| S-5 | backlog/d' "$RP"; fails "I1 a listed case without a row" "1 listed case(s) without a verdict or backlog id: S-5"
fresh; edit "$RP" "| S-5 | backlog W-12 | not walked |" "| S-5 | backlog W-12 | not walked |\n| S-1 | PASS | again |"
fails "I2 a case with two rows" "the report has more than one row for: S-1"
fresh; edit "$RP" "| S-5 | backlog W-12 | not walked |" "| S-5 | backlog W-12 | not walked |\n| S-6 | PASS | new |"
fails "I3 an id the case list does not have" "the report has id(s) the case list does not: S-6"
fresh; edit "$RP" "| S-5 | backlog W-12 | not walked |" "| S-5 | backlog W-12 | not walked |\n\n| S-1 | FAIL P1 | walked again |"
fails "I4 a second row, cut off from its table by a blank line" "the report has row(s) outside a verdict table for: S-1"
fresh; edit "$RP" "| S-5 | backlog W-12 | not walked |" "Lead note\n| S-5 | backlog W-12 | not walked |"
fails "I5 a row after a paragraph that ended its table" "the report has row(s) outside a verdict table for: S-5"

# ---- X the inputs of the independent review of PR #44 (round 1), as the reviewer gave them (their CASES line is gone) ----
passes() { local out rc; out=$(stage "$RP"); rc=$?; check "$rc" 0 "$1 -> PASS"; [ "$rc" = 0 ] || printf '%s\n' "$out" | sed 's/^/     | /'; }
mini() { # [<verdict cell>] [<id>]: one listed case TC-1, one report row
    config "\"stage_tour_cases\": \"$CL\", "
    printf '| ID | Goal |\n|---|---|\n| TC-1 | test |' > "$CL"
    printf 'Tour date: %s\n\n| ID | Verdict |\n|---|---|\n| %s | %s |' "$(day 0)" "${2:-TC-1}" "${1:-PASS}" > "$RP"
}
bom() { { printf '\357\273\277'; cat "$1"; } > "$1.bom" && mv "$1.bom" "$1"; }
SECOND='\n\n## Next\n\n| ID | Goal |\n|---|---|\n| TC-2 | test |'
mini; passes "X0 the reviewer's fixture"
mini; printf '\n\nTC-2 | test |' >> "$CL"; fails "X1 a listed row cut off from its table, without its leading pipe" "case list has 1 line(s) with a \"|\" outside an ID table: 'TC-2 | test |'"
mini PASS TC-2; printf "$SECOND" >> "$CL"; bom "$CL"; fails "X2 a byte order mark before the first list table" "1 listed case(s) without a verdict or backlog id: TC-1"
mini PASS TC-2; edit "$CL" '|---|---|' '|---|x---|'; printf "$SECOND" >> "$CL"; fails "X3 an ID header with a malformed separator" "case list has 3 line(s) with a \"|\" outside an ID table: '| ID | Goal |', '|---|x---|', '| TC-1 | test |'"
mini; bom "$RP"; passes "X4 a byte order mark before the report's date"
mini; sed -i.bak 's/^|/    |/' "$RP"; fails "X5 verdict rows indented by four spaces" "1 listed case(s) without a verdict or backlog id: TC-1"
mini; edit "$RP" '| ID | Verdict |' '<!--\n| ID | Verdict |'; printf '\n\n-->' >> "$RP"; fails "X6 verdict rows in an HTML comment" "1 listed case(s) without a verdict or backlog id: TC-1"
mini; edit "$RP" "Tour date: $(day 0)" "<!--\nTour date: $(day 0)\n-->"; fails "X7 the date in an HTML comment" "the report needs exactly one Tour date line, it has 0"
mini; printf '\n> Lead note' >> "$RP"; passes "X8 a blockquote directly after the last row"
for v in 'EXTERNAL — no time' 'EXTERNAL — ayar kapalı' 'CASE-WRONG — fixture not available' 'EXTERNAL — no  fixture' 'EXTERNAL — data is shared' \
         'CASE-WRONG — decision D-42 requires shared data across workspaces' 'backlog <id123>' 'backlog TBD' 'backlog ?' 'backlog -'; do
    mini "$v"; fails "X9 '$v'" "TC-1 has no valid verdict: "
done
mini 'CASE-WRONG — decision D-42 requires shared data across workspaces · backlog B-77'; passes "X10 the same words next to a backlog id"
for v in 'backlog [B-77](https://example.test/77)' 'backlog [#123](https://example.test/123)' '[backlog #123](https://example.test/123)' 'backlog #123'; do mini "$v"; passes "X11 '$v'"; done

# round 2 of that review
for v in 'EXTERNAL — provider · backlog  W-12' "$(printf 'backlog \t W-12')" 'backlog W-12.3' 'backlog [W-12.3](https://example.invalid/12)'; do mini "$v"; passes "X12 '$v'"; done
for v in 'backlog W-12.<n>' 'backlog W-12.3<n>' 'backlog [W-12.<n>](https://example.invalid/12)' 'backlog  TBD'; do mini "$v"; fails "X13 '$v'" "TC-1 has no valid verdict: "; done
FENCE='```'
before() { { printf "$2"; cat "$1"; } > "$1.new" && mv "$1.new" "$1"; }
mini; before "$RP" "<!-- Example opener:\n${FENCE}md\n-->\n\n"; passes "X14 a fence marker in a closed comment before the report"
mini; printf "\n\n<!--\n$FENCE\n-->$SECOND" >> "$CL"; fails "X15 a listed case after a fence marker in a closed comment" "1 listed case(s) without a verdict or backlog id: TC-2"
mini; printf "\n\n  <!-- note -->$SECOND" >> "$CL"; fails "X16 a listed case after a closed comment indented by two spaces" "1 listed case(s) without a verdict or backlog id: TC-2"
mini; printf "\n\n$FENCE\n<!--\n$FENCE$SECOND" >> "$CL"; fails "X17 a listed case after a comment marker in a closed fence" "1 listed case(s) without a verdict or backlog id: TC-2"
mini; printf "\n\n<!-- note$SECOND" >> "$CL"; passes "X18 a comment that is never closed hides the rest (known limit)"
mini; printf "\n\n$FENCE$SECOND" >> "$CL"; passes "X19 a fence that is never closed hides the rest (known limit)"
mini; printf "\n\n$FENCE\`\n$FENCE$SECOND\n$FENCE\`" >> "$CL"; passes "X20 a shorter fence marker does not close a fence"

# ---- U usage ----
stage >/dev/null; check "$?" 2 "U1 no report argument -> 2"
fresh; stage "$RP" --review "$RP" >/dev/null; check "$?" 2 "U2 --review is not an option of stage -> 2"
stage "$RP" --max-age 30 >/dev/null; check "$?" 2 "U3 the 7 days are not an option -> 2"
printf '{ not json' > slice-method.json; out=$(stage "$RP"); check "$?" 2 "U4 unreadable config -> 2"; hasnt "$out" "Traceback" "U4 says so without a traceback"
printf '[]' > slice-method.json; out=$(stage "$RP"); check "$?" 2 "U5 a config that is not an object -> 2"; hasnt "$out" "Traceback" "U5 says so without a traceback"
fresh; stage "$RP" --config nope.json >/dev/null; check "$?" 2 "U6 a named --config that is missing -> 2"

echo "test-stage-tour: ok=$ok fail=$bad"; [ "$bad" -eq 0 ]
