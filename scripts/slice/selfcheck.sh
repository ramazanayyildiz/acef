#!/bin/bash
# selfcheck.sh [--scan-only] [--stack <name>]... — the Slice lane's own gate. Exit 0 only when every check that ran passed.
#
# Core checks (always): bash -n and python compile of scripts/slice · every core JSON parses · templates carry their
#   placeholders and required sections · slice.md <= 150 lines · core self-tests (scripts/slice/tests) · metrics.py
#   on the bundled fixture · the neutrality scan (below).
# Stack checks, per adapter stacks/<name>/ (bash -n, JSON, php -l or other syntax checks, stacks/<name>/tests): run only
#   when every command in its profile.json "selfcheck": {"requires": [...]} answers "<cmd> --version" with exit 0;
#   otherwise the adapter prints "SKIP stack <name> (missing: …)" and does not fail the run. --stack <name> forces the
#   adapter's checks (a missing prerequisite then FAILS). A Node-only machine therefore passes without php.
# Neutrality scan: the core (method/SLICE_LANE.md, templates/slice, schemas, docs/slice-lane, scripts/slice) names no
#   stack, tool of a stack, or source project — words: source project names, laravel, livewire, php, phpunit, phpstan,
#   blade, eloquent, octane, artisan, composer — and carries no source-project identifiers (backlog ids B7/B27/B28/B40,
#   the CACHE_DRIVER/CACHE_STORE example, source ports 8127–8139). Allowed: docs/slice-lane/SOURCES.md (provenance),
#   the adoption guide's "## Laravel profile" section, docs/slice-lane/TEST-RUN.md's "## Bootstrap example (Laravel)"
#   section, this file and its own test. Every {{key}} the adoption guide
#   names must be used by a core template or the core example. --scan-only runs just the scan.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)   # acef repo root (this file: scripts/slice/selfcheck.sh)
cd "$ROOT" || exit 2
SCAN_ONLY=0; FORCE=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --scan-only) SCAN_ONLY=1; shift;;
        --stack) [ $# -ge 2 ] || { echo "usage: selfcheck.sh [--scan-only] [--stack <name>]..." >&2; exit 2; }
                 NAME=$2; while [ "${NAME%/}" != "$NAME" ]; do NAME=${NAME%/}; done   # "laravel/" -> "laravel"
                 case "$NAME" in ''|*/*|.|..) echo "--stack takes a stack name under stacks/, not a path: $2" >&2; exit 2;; esac
                 [ -f "stacks/$NAME/profile.json" ] || { echo "no such stack: stacks/$NAME (no profile.json)" >&2; exit 2; }
                 FORCE="$FORCE$NAME "; shift 2;;
        *) echo "usage: selfcheck.sh [--scan-only] [--stack <name>]..." >&2; exit 2;;
    esac
done
ok=0; bad=0
pass() { printf 'ok   %s\n' "$1"; ok=$((ok + 1)); }
fail() { printf 'FAIL %s\n' "$1"; bad=$((bad + 1)); }

# ---------------------------------------------------------------- neutrality scan (core)
WORDS='jakomeet|b2press|rebuild|unusualspace|us-crm|laravel|livewire|(^|[^a-z])php([^a-z]|$)|phpunit|phpstan|blade|eloquent|octane|artisan|composer'
IDS='(^|[^A-Za-z0-9-])B(7|27|28|40)([^0-9]|$)|CACHE_DRIVER|CACHE_STORE|(^|[^0-9])81(2[7-9]|3[0-9])([^0-9]|$)'
CORE="method/SLICE_LANE.md templates/slice schemas docs/slice-lane scripts/slice"
# Exemptions are exact paths (never basenames): a planted templates/slice/x/adoption.md is scanned like any file.
EXEMPT='^(docs/slice-lane/SOURCES\.md|docs/slice-lane/adoption\.md|docs/slice-lane/TEST-RUN\.md|scripts/slice/selfcheck\.sh|scripts/slice/tests/test-selfcheck\.sh):'
# shellcheck disable=SC2086
LEAKS=$(grep -rnIiE "$WORDS|$IDS" $CORE | grep -vE "$EXEMPT")
# Section-scoped exemptions: adoption.md "## Laravel profile", TEST-RUN.md "## Bootstrap example (Laravel)".
ADOPT=$( { awk -v f=docs/slice-lane/adoption.md '/^## /{s=($0=="## Laravel profile")} !s{print f ":" NR ":" $0}' docs/slice-lane/adoption.md
    awk -v f=docs/slice-lane/TEST-RUN.md '/^## /{s=($0=="## Bootstrap example (Laravel)")} !s{print f ":" NR ":" $0}' docs/slice-lane/TEST-RUN.md; } \
    | grep -iE "$WORDS|$IDS")
[ -z "$LEAKS$ADOPT" ] && pass "core names no stack, stack tool, or source project" || {
    fail "core names a stack, stack tool, or source project"; printf '%s\n' "$LEAKS" "$ADOPT" | sed '/^$/d; s/^/    /'; }
UNUSED=""
for k in $(grep -oE '\{\{[a-z0-9_]+\}\}' docs/slice-lane/adoption.md | sort -u); do
    grep -rqF -- "$k" templates/slice docs/slice-lane/examples || UNUSED="$UNUSED$(grep -nF -- "$k" docs/slice-lane/adoption.md | sed 's#^#docs/slice-lane/adoption.md:#')
"
done
[ -z "$UNUSED" ] && pass "adoption guide names only placeholders the core uses" || {
    fail "adoption guide names a placeholder no core template or example uses"; printf '%s' "$UNUSED" | sed 's/^/    /'; }
if [ "$SCAN_ONLY" = 1 ]; then
    echo "SELFCHECK $([ "$bad" -eq 0 ] && echo PASS || echo FAIL) ok=$ok fail=$bad (scan only)"
    [ "$bad" -eq 0 ]; exit $?
fi

# ---------------------------------------------------------------- core checks
for f in scripts/slice/*.sh scripts/slice/tests/*.sh; do
    [ -f "$f" ] || continue
    bash -n "$f" 2>/dev/null && pass "bash -n $f" || fail "bash -n $f"
done
for f in scripts/slice/*.py; do
    python3 -I -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' "$f" && pass "python compile $f" || fail "python compile $f"
done
json_ok() { python3 -I -c 'import json,sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$1" 2>/dev/null && pass "json $1" || fail "json $1"; }
for f in schemas/slice-*.json schemas/stack-profile.schema.json docs/slice-lane/examples/*.json; do [ -f "$f" ] && json_ok "$f"; done

need() { # <file> <literal>...
    local f=$1; shift
    for s in "$@"; do grep -Fq -- "$s" "$f" && pass "$f has '$s'" || fail "$f missing '$s'"; done
}
need templates/slice/slice.md '<SLICE-ID>' '## Standart uyumu' 'Kullanım taraması' '## Boyut ve derinlik' '## İzinli dosyalar' '### Ekler (koordinatör, tarihli)' '## Kabul maddeleri' 'Mutasyonlar' '## Kapanış notu'
n=$(wc -l <templates/slice/slice.md | tr -d ' '); [ "$n" -le 150 ] && pass "templates/slice/slice.md $n <= 150 lines" || fail "templates/slice/slice.md $n > 150 lines"
need templates/slice/dev-report.md '<SLICE-ID>' '## Kırmızı-önce kanıtı' '## İnceleme öncesi öz-denetim' '## Mutasyonlar' '## Maliyet' 'Duvar-saati-geliştirme-dk:' 'Duvar-saati-dilim-dk:' 'Token-geliştirici:' 'Token-inceleme:' 'Token-toplam:'
need templates/slice/review-brief.md '<SLICE-ID>' 'review-checklist.md' 'iddiaları doğrula' '<paket-öneki>' 'TAM eki' 'needs_validation' 'Etiket adayı' 'her kural için 3–5 mutasyon' 'para ve göç dilimlerinde ZORUNLU' 'LICENSES/security-audit-MIT.txt'
[ -f LICENSES/security-audit-MIT.txt ] && grep -q 'Copyright (c) 2025-2026 Cloudflare, Inc.' LICENSES/security-audit-MIT.txt && pass "LICENSES/security-audit-MIT.txt present" || fail "LICENSES/security-audit-MIT.txt missing"
need docs/slice-lane/SOURCES.md 'LICENSES/security-audit-MIT.txt' '/Users/ramazanayyildiz/CODE/Ram/live-learning' 'Adoption status at import'
need templates/slice/review-checklist.md '## A —' '## B —' '## C —' '## D —' '## E —' 'scrollWidth <= 390' 'yalnız dilim UI'"'"'a dokunuyorsa' 'AYNI inceleyici oturumunda'
need templates/slice/review-r2.md '<SLICE-ID>' 'Aynı inceleyici oturumu' 'git diff <önceki-sha> <yeni-sha>'
# Round-2 scope (owner decision 2026-11-03): generated brief, narrow by default, fixed scope/session lines
need templates/slice/review-r2.md 'Review scope: <narrow | full> — <gerekçe>' 'Reviewer session: <same' '## Kapsam' 'scripts/slice/review-r2.py brief' 'Hiçbir inceleme turu tam takım gerektirmez'
need method/SLICE_LANE.md 'scripts/slice/review-r2.py brief' 'Reviewers owe no full suite' 'the one full run that is due is the integration run'
need templates/slice/closing-note.md 'Review scope:'
need templates/slice/slice.md 'Yarış testleri' 'Review scope (r2+)'
need templates/slice/closing-note.md 'Süre-geliştirme-dk:' 'Süre-inceleme-dk:' 'REVISE-turu:' 'Kaçan-hata:' 'Etiket adayı:'
# Unverified claims are tested before work builds on them (owner decision 2026-12-23)
for f in templates/slice/slice.md templates/slice/review-r2.md; do
    need "$f" 'Sonraki adım doğrulanmamış bir kod ya da sağlayıcı iddiasına dayanıyorsa önce onu sına'
done
need templates/slice/review-checklist.md '| A8 |' 'gerçek sağlayıcı yolu (test ortamı) denendi mi' 'gerçek ödeme ya da mesaj gönderilmez' 'yeni kanıt dosyası açılmaz' 'Koşullardan biri yoksa "uygulanmaz: <dış sağlayıcı' '"denenmedi: <neden>"'
need method/SLICE_LANE.md 'a fix that rests on an unverified code or provider claim tests that'
if grep -q 'A8-' templates/slice/review-checklist.md; then fail "row A8 names an evidence file that method/control-dosing.json sliceEvidence does not list"; else pass "row A8 names no evidence file"; fi
need templates/slice/invariants-skeleton.md '**Kural**' '**Kaynak**' '**Nasıl sınanır**' '**Sabitleyen testler**' 'I<n>'
need templates/slice/locks.md '<SLICE-ID>'
need templates/slice/module-CLAUDE.md '<Modül>' '## Hard rules' '## Error codes' '{{boundary_check}}'
need templates/slice/slice.md '{{test_command}}' '{{static_analysis}}' '{{boundary_check}}' '{{standards_check}}'
need schemas/slice-method.schema.json '"stack_profile"'
need docs/slice-lane/adoption.md '## Adopt in a new stack' '## Laravel profile'
need templates/slice/exploration-tour.md 'FINDINGS: <n>' '390×844'
# Product language (owner decision 2026-10-27, method/PRODUCT_LANGUAGE.md): target-user line, profiles, section F, goal tour
TU='Hedef kullanıcı: <profil> · Bu ekranda yapacağı iş: <görev>'
need templates/slice/intake-card.md "$TU"
need templates/slice/slice.md "$TU"
need templates/slice/review-brief.md "$TU" 'Hedef kullanıcı burada asıl işini yapabiliyor mu'
need templates/slice/review-checklist.md '## F —' 'Hedef kullanıcı burada asıl işini yapabiliyor mu' 'Ham ajan notu' 'yasak değil'
need templates/slice/user-profiles.md '## Profil: <ad' '### Kim' '### Geldiği iş' '### Bildikleri' '### Kullandığı kelimeler' '### Kafa karıştırabilecek terimler' '### Cihaz ve bağlam' '### İhtiyaçları' 'Son gerçek kullanımla karşılaştırma:' 'Profil yetki rolü değildir' 'yasak listesi DEĞİLDİR'
need templates/slice/user-goal-tour.md 'GÖREV: TAMAMLANDI' 'gerçek kullanıcı testi DEĞİLDİR' 'Gerçek dış eylem yok' 'Verilmeyenler:' 'Görevi bitirmek dış eylem izni vermez' '390×844'
need templates/slice/exploration-tour.md 'user-goal-tour.md'
# Slice tours (owner decision 2026-11-05, method/SLICE_LANE.md step 3b): behaviour trigger, mode, record fields
need method/SLICE_LANE.md '3b. **Slice tour**' 'not file names' 'scripts/slice/tour.py check' 'never "not applicable"'
need templates/slice/user-goal-tour.md 'Mode: slice | outcome' 'FINDINGS: <n>' 'Coverage: complete | incomplete' 'Not reached'
need templates/slice/closing-note.md 'Tour:' 'Tur-dk:'
need templates/slice/review-brief.md 'Tour report: <rapor yolu>' 'Tour exemption: confirmed'
need templates/slice/review-checklist.md '## G — Dilim turu'
need templates/slice/review-r2.md 'Tour dispositions: carried forward'
need templates/slice/user-goal-tour.md '**slice modunda** bulgular dilimin güncel inceleme turuna girer'
# Stage tour check (owner decision 2026-12-23, method/SLICE_LANE.md step 3c): verdict per listed case, 7 days, own database
need method/SLICE_LANE.md '3c. **Stage tour by Codex**' 'scripts/slice/tour.py stage <report.md>' 'One throwaway database per tester' 'older than 7 days' 'What the check does not see' 'must exit 0 (3c)'
need templates/slice/user-goal-tour.md 'Her test ajanına ayrı, tek kullanımlık veritabanı' 'scripts/slice/tour.py stage <report.md>' 'Tour date: <YYYY-MM-DD' 'EXTERNAL — <kalan adım, kim yapacak> · backlog <id>' '| ID | Verdict |'
need schemas/slice-method.schema.json '"user_profiles"' '"stage_tour_cases"' '"require_scope"' '"scopes"'
# Test scope from the diff (owner decision 2026-12-26, method/SLICE_LANE.md "Test budget")
need method/SLICE_LANE.md '**The gate takes its test scope from the diff**' '--base <merge>^1' '"Not due" means' 'Review date: 2027-01-23'
need method/PRODUCT_LANGUAGE.md 'need to know or do something now' 'raw agent notes' 'not real user testing'
need method/TEST_PIPELINE.md 'Every status assertion on a user-visible runtime path should be paired with a content or negative assertion' 'UI-visible claims cannot close on non-UI evidence alone' 'Adding text to a screen so that a test can find it is a defect'

# CHANGELOG rule (AGENTS.md "Changelog"): a branch that changes method, scripts, templates, schemas or skills against
# the merge base with origin/main (committed, uncommitted or untracked) also changes CHANGELOG.md. No origin/main or
# no git = the check is skipped and says so.
cl_base=$(git merge-base HEAD origin/main 2>/dev/null || true)
if [ -n "$cl_base" ]; then
    cl_changed=$( { git diff --name-only "$cl_base" 2>/dev/null; git ls-files --others --exclude-standard 2>/dev/null; } | sort -u)
    cl_code=$(printf '%s\n' "$cl_changed" | grep -E '^(method|scripts|templates|schemas|skills)/' || true)
    if [ -z "$cl_code" ]; then pass "changelog rule (no framework change since origin/main)"
    elif printf '%s\n' "$cl_changed" | grep -qx 'CHANGELOG.md'; then pass "changelog rule (CHANGELOG.md updated)"
    else fail "changelog rule: framework files changed without a CHANGELOG.md entry: $(printf '%s' "$cl_code" | tr '\n' ' ')"; fi
else
    printf 'skip changelog rule (no origin/main merge base)\n'
fi
need templates/slice/intake-card.md 'Bilinen tuzaklar:' 'acef-note'
need templates/slice/closing-note.md 'ACEF-gözlem:'
need templates/slice/closing-note.md 'Dedektör:'
need templates/slice/dev-report.md 'ACEF-gözlem:'
# Model choice (owner decision 2026-10-27, method/MODEL_CHOICE.md): one class table for Claude and Codex, effort, waiting
need method/MODEL_CHOICE.md '| critical |' '| mechanical |' '| light |' 'terra' '## Empty review' '## Effort' '## Waiting' 'acef-note add'
need method/MODEL_CHOICE.md 'roleModels' '--routing-role-model' 'Cost note: review roles only'
need templates/slice/intake-card.md 'Model: <sınıf> → <model> (MODEL_CHOICE.md)' 'Effort:'
need templates/slice/review-brief.md 'Model: <sınıf> → <model> (MODEL_CHOICE.md)' 'Effort:'
need templates/slice/dev-report.md 'Effort:'

run_test() { local out; out=$("$1" 2>&1) && pass "$1" || { fail "$1"; printf '%s\n' "$out" | grep -v '^ok ' | sed 's/^/    /'; }; }
for t in scripts/slice/tests/test-*.sh; do [ -f "$t" ] && run_test "$t"; done

out=$(python3 -I scripts/slice/metrics.py --no-git scripts/slice/tests/fixtures/slices --backlog scripts/slice/tests/fixtures/slices/backlog.md --label fixture 2>&1); rc=$?
[ "$rc" -eq 0 ] && pass "metrics.py fixture exit 0" || fail "metrics.py fixture exit $rc"
printf '%s\n' "$out" | grep -q '^| DEMO-01 | KAPANDI | TAM | var | 2 | 1 | REVISE | PASS | 40 (not) | 25 (not) | yok | narrow | doğrulanmadı |$' && pass "metrics.py DEMO-01 row" || fail "metrics.py DEMO-01 row"
printf '%s\n' "$out" | grep -q '^| P01-DEMO-02 | .* | 2 | 1 | PASS | REVISE (son inceleme) |' && pass "metrics.py evidence reviews + prompt skipped" || fail "metrics.py evidence reviews"
printf '%s\n' "$out" | grep -q 'aday: B1' && pass "metrics.py escaped candidate" || fail "metrics.py escaped candidate"

# ---------------------------------------------------------------- stack checks (per adapter)
for d in stacks/*/; do
    s=$(basename "$d"); [ -f "$d/profile.json" ] || { fail "stacks/$s has no profile.json"; continue; }
    REQ=$(python3 -I -c 'import json,sys; print(" ".join(((json.load(open(sys.argv[1], encoding="utf-8")).get("selfcheck") or {}).get("requires")) or []))' "$d/profile.json" 2>/dev/null) \
        || { fail "stacks/$s/profile.json unreadable"; continue; }
    MISSING=""
    for c in $REQ; do command -v "$c" >/dev/null 2>&1 && "$c" --version >/dev/null 2>&1 </dev/null || MISSING="$MISSING $c"; done
    case "$FORCE" in *" $s "*) FORCED=1;; *) FORCED=0;; esac
    if [ -n "$MISSING" ] && [ "$FORCED" = 0 ]; then
        printf 'SKIP stack %s (missing:%s; pass --stack %s to force)\n' "$s" "$MISSING" "$s"; continue
    fi
    [ -z "$MISSING" ] || fail "stack $s forced but prerequisites missing:$MISSING"
    for f in "$d"*.sh "$d"tests/*.sh; do [ -f "$f" ] || continue; bash -n "$f" 2>/dev/null && pass "bash -n ${f#./}" || fail "bash -n ${f#./}"; done
    for f in "$d"*.json "$d"examples/*.json "$d"standards/*.json; do [ -f "$f" ] && json_ok "${f#./}"; done
    for f in "$d"*.php; do [ -f "$f" ] || continue; php -l "$f" >/dev/null 2>&1 && pass "php -l ${f#./}" || fail "php -l ${f#./}"; done
    for t in "$d"tests/test-*.sh; do [ -f "$t" ] && run_test "${t#./}"; done
done

echo "SELFCHECK $([ "$bad" -eq 0 ] && echo PASS || echo FAIL) ok=$ok fail=$bad"
[ "$bad" -eq 0 ]
