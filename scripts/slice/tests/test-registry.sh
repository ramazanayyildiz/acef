#!/bin/bash
# Self-test for scripts/slice/registry.py (check-surface & check-graduation).
#   S1..S8  check-surface cases
#   G1..G10 check-graduation cases
#   U1      invalid args / bad subcommand -> exit 2
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd -P)
S="$HERE/registry.py"
T=$(mktemp -d "${TMPDIR:-/tmp}/sm-registry.XXXXXX"); trap 'rm -rf "$T"' EXIT
ok=0; bad=0
check() { if [ "$1" = "$2" ]; then echo "ok   $3"; ok=$((ok+1)); else echo "FAIL $3 (got $1, want $2)"; bad=$((bad+1)); fi; }
has() { printf '%s\n' "$1" | grep -qF -- "$2" && check 1 1 "$3" || check 0 1 "$3"; }
reg() { python3 -I "$S" "$@"; }

R="$T/repo"
mkdir -p "$R/docs/ai" "$R/docs/slices" "$R/resources/views" "$R/scripts" "$R/app"
cd "$R" || exit 2
git init -q -b main && git config user.email t@t && git config user.name t

cat > slice-method.json <<'EOF'
{
  "routing": {
    "ui_paths": ["\\.blade\\.php$", "^resources/views/"]
  }
}
EOF
echo "<?php echo 1;" > app/Service.php
echo "<button wire:confirm=\"ok\">Old</button>" > resources/views/page.blade.php
echo "#!/bin/sh" > scripts/standards-check.sh
git add . && git commit -qm base
BASE=$(git rev-parse HEAD)

# S1: non-UI diff -> SKIP (0)
git checkout -qb s1 "$BASE"
echo "// change" >> app/Service.php
git commit -qam non-ui
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json 2>&1); RC=$?
check "$RC" 0 "S1 non-UI diff exits 0"
has "$OUT" "REGISTRY-SURFACE SKIP" "S1 prints SKIP"

# S2: UI diff, missing registry -> FAIL (1)
git checkout -qb s2 "$BASE"
echo "<div>hi</div>" >> resources/views/page.blade.php
git commit -qam ui-no-reg
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json 2>&1); RC=$?
check "$RC" 1 "S2 missing registry exits 1"
has "$OUT" "pattern registry not found" "S2 reports missing registry"

# S3: UI diff, PARTIAL registry with only backend patterns -> FAIL (1)
cat > docs/ai/pattern-registry.json <<'EOF'
{
  "schemaVersion": 2,
  "status": "PARTIAL",
  "patterns": [
    { "id": "backend.sample", "surfaces": ["api"] }
  ],
  "doNotCopy": []
}
EOF
git add docs/ai/pattern-registry.json && git commit -qm reg-backend-only
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json 2>&1); RC=$?
check "$RC" 1 "S3 backend-only registry exits 1"
has "$OUT" "no 'ui' surface pattern" "S3 reports missing ui pattern"

# S4: PARTIAL registry + unconfirmed risk acceptance -> FAIL (1)
cat > docs/slices/DEMO.md <<'EOF'
# DEMO
- Registry risk acceptance: pilot UI screen
EOF
cat > docs/slices/DEMO-review.md <<'EOF'
Verdict: REVISE
- Registry risk acceptance: confirmed — pilot UI screen
EOF
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json --slice docs/slices/DEMO.md --review docs/slices/DEMO-review.md 2>&1); RC=$?
check "$RC" 1 "S4 unconfirmed (REVISE) risk acceptance exits 1"

# S5: PARTIAL registry + reviewer-confirmed risk acceptance + PASS -> PASS (0)
cat > docs/slices/DEMO-review.md <<'EOF'
Verdict: PASS
- Registry risk acceptance: confirmed — pilot UI screen
EOF
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json --slice docs/slices/DEMO.md --review docs/slices/DEMO-review.md 2>&1); RC=$?
check "$RC" 0 "S5 confirmed risk acceptance + PASS exits 0"
has "$OUT" "REGISTRY-SURFACE PASS" "S5 prints PASS"

# S6: UI diff, registry with surfaces:["ui"] pattern -> PASS (0)
cat > docs/ai/pattern-registry.json <<'EOF'
{
  "schemaVersion": 2,
  "status": "PARTIAL",
  "patterns": [
    { "id": "ui.confirm-modal", "surfaces": ["ui"] }
  ],
  "doNotCopy": [
    { "id": "ui.legacy.wire-confirm", "reason": "Use x-confirm", "matchRegex": "wire:confirm\\s*=" }
  ]
}
EOF
git add docs/ai/pattern-registry.json && git commit -qm reg-ui
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json 2>&1); RC=$?
check "$RC" 0 "S6 ui pattern registry exits 0"
has "$OUT" "ui_patterns=1" "S6 reports ui_patterns=1"

# S7: UI diff adding wire:confirm= -> FAIL (1)
git checkout -qb s7 HEAD
echo '<button wire:confirm="Sure?">Delete</button>' >> resources/views/page.blade.php
git commit -qam add-wire-confirm
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json 2>&1); RC=$?
check "$RC" 1 "S7 added wire:confirm exits 1"
has "$OUT" "doNotCopy 'ui.legacy.wire-confirm'" "S7 names matched doNotCopy id"

# S8: wire:confirm= only on untouched context line -> PASS (0)
git checkout -qb s8 "$BASE"
mkdir -p docs/ai
cat > docs/ai/pattern-registry.json <<'EOF'
{
  "schemaVersion": 2,
  "status": "PARTIAL",
  "patterns": [
    { "id": "ui.confirm-modal", "surfaces": ["ui"] }
  ],
  "doNotCopy": [
    { "id": "ui.legacy.wire-confirm", "reason": "Use x-confirm", "matchRegex": "wire:confirm\\s*=" }
  ]
}
EOF
echo "<p>safe line</p>" >> resources/views/page.blade.php
git add docs/ai/pattern-registry.json resources/views/page.blade.php && git commit -qm untouched-wire-confirm
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json 2>&1); RC=$?
check "$RC" 0 "S8 untouched wire:confirm context line exits 0"
has "$OUT" "REGISTRY-SURFACE PASS" "S8 prints PASS"

# G1: no closing note, no --require -> SKIP (0)
cat > "$T/g1.md" <<'EOF'
# DEMO
Just a spec without closing note.
EOF
OUT=$(reg check-graduation "$T/g1.md" --repo "$R" 2>&1); RC=$?
check "$RC" 0 "G1 no closing note exits 0"
has "$OUT" "REGISTRY-GRADUATION SKIP" "G1 prints SKIP"

# G2: closing note missing Kalıp mezunu -> FAIL (1)
cat > "$T/g2.md" <<'EOF'
# DEMO
## Kapanış notu (2026-12-21)
- Karar: PASS
EOF
OUT=$(reg check-graduation "$T/g2.md" --repo "$R" 2>&1); RC=$?
check "$RC" 1 "G2 missing Kalıp mezunu exits 1"

# G3: placeholder -> FAIL (1)
cat > "$T/g3.md" <<'EOF'
## Kapanış notu
- Kalıp mezunu: <pattern:<id> | yok — gerekçe>
EOF
OUT=$(reg check-graduation "$T/g3.md" --repo "$R" 2>&1); RC=$?
check "$RC" 1 "G3 placeholder exits 1"

# G4: bare yok -> FAIL (1)
cat > "$T/g4.md" <<'EOF'
## Kapanış notu
- Kalıp mezunu: yok
EOF
OUT=$(reg check-graduation "$T/g4.md" --repo "$R" 2>&1); RC=$?
check "$RC" 1 "G4 bare yok exits 1"

# G5: yok with concrete reason -> PASS (0)
cat > "$T/g5.md" <<'EOF'
## Kapanış notu
- Kalıp mezunu: yok — tekil veri düzeltmesi
EOF
OUT=$(reg check-graduation "$T/g5.md" --repo "$R" 2>&1); RC=$?
check "$RC" 0 "G5 yok with reason exits 0"
has "$OUT" "REGISTRY-GRADUATION PASS" "G5 prints PASS"

# G6: pattern:<valid-id> -> PASS (0)
cat > "$T/g6.md" <<'EOF'
## Kapanış notu
- Kalıp mezunu: pattern:ui.confirm-modal
EOF
OUT=$(reg check-graduation "$T/g6.md" --repo "$R" 2>&1); RC=$?
check "$RC" 0 "G6 valid pattern id exits 0"

# G7: pattern:<missing-id> -> FAIL (1)
cat > "$T/g7.md" <<'EOF'
## Kapanış notu
- Kalıp mezunu: pattern:ui.nope
EOF
OUT=$(reg check-graduation "$T/g7.md" --repo "$R" 2>&1); RC=$?
check "$RC" 1 "G7 missing pattern id exits 1"

# G8: doNotCopy:<valid-id>, check:scripts/standards-check.sh -> PASS (0)
cat > "$T/g8.md" <<'EOF'
## Kapanış notu
- Kalıp mezunu: doNotCopy:ui.legacy.wire-confirm, check:scripts/standards-check.sh
EOF
OUT=$(reg check-graduation "$T/g8.md" --repo "$R" 2>&1); RC=$?
check "$RC" 0 "G8 valid doNotCopy + check exits 0"

# G9: check:scripts/nope.sh -> FAIL (1)
cat > "$T/g9.md" <<'EOF'
## Kapanış notu
- Kalıp mezunu: check:scripts/nope.sh
EOF
OUT=$(reg check-graduation "$T/g9.md" --repo "$R" 2>&1); RC=$?
check "$RC" 1 "G9 missing check path exits 1"

# G10: fenced Kalıp mezunu ignored -> FAIL (1)
cat > "$T/g10.md" <<'EOF'
## Kapanış notu
```markdown
- Kalıp mezunu: pattern:ui.confirm-modal
```
EOF
OUT=$(reg check-graduation "$T/g10.md" --repo "$R" 2>&1); RC=$?
check "$RC" 1 "G10 fenced Kalıp mezunu ignored exits 1"

# U1: invalid subcommand -> exit 2
OUT=$(reg bad-cmd 2>&1); RC=$?
check "$RC" 2 "U1 bad subcommand exits 2"

# W1: check-surface --warn-only on added wire:confirm= -> WARN + exit 0
git checkout -qb w1 s7
OUT=$(reg check-surface --repo "$R" --base "$BASE" --head HEAD --config slice-method.json --warn-only 2>&1); RC=$?
check "$RC" 0 "W1 check-surface --warn-only exits 0"
has "$OUT" "WARN:" "W1 prints WARN:"
has "$OUT" "REGISTRY-SURFACE WARN" "W1 prints REGISTRY-SURFACE WARN"

# W2: check-graduation --warn-only on missing Kalıp mezunu -> WARN + exit 0
OUT=$(reg check-graduation "$T/g2.md" --repo "$R" --warn-only 2>&1); RC=$?
check "$RC" 0 "W2 check-graduation --warn-only exits 0"
has "$OUT" "WARN:" "W2 prints WARN:"
has "$OUT" "REGISTRY-GRADUATION WARN" "W2 prints REGISTRY-GRADUATION WARN"

echo "test-registry: ok=$ok fail=$bad"
[ "$bad" -eq 0 ]
