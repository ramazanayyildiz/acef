#!/usr/bin/env bash
set -euo pipefail

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/test-authenticity.py"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-authenticity.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

ok=0
fail=0

pass() { ok=$((ok + 1)); echo "ok   $1"; }
bad()  { fail=$((fail + 1)); echo "FAIL $1: $2"; }

run_scan() {
  local base="$1" head="$2"; shift 2
  OUT="$(python3 -I -B "$SCRIPT" --repo "$REPO" --base "$base" --head "$head" "$@" 2>&1)" && RC=0 || RC=$?
}

REPO="$TMP/repo"
mkdir -p "$REPO/app" "$REPO/tests/Feature"
git -C "$REPO" init -q -b main
git -C "$REPO" config user.email "test@example.com"
git -C "$REPO" config user.name "Test"

cat >"$REPO/app/Foo.php" <<'PHP'
<?php
class Foo { public int $v = 1; }
PHP
cat >"$REPO/tests/Feature/LegacyTest.php" <<'PHP'
<?php

final class LegacyTest extends TestCase
{
    public function test_old_fake_green(): void
    {
        $this->assertTrue(true);
    }

    public function test_clean_existing(): void
    {
        $this->assertSame(2, 1 + 1);
    }
}
PHP
git -C "$REPO" add -A
git -C "$REPO" commit -q -m "base"
BASE="$(git -C "$REPO" rev-parse HEAD)"

# 1. Non-test change -> SKIP
echo "// note" >>"$REPO/app/Foo.php"
git -C "$REPO" commit -qam "non-test"
H1="$(git -C "$REPO" rev-parse HEAD)"
run_scan "$BASE" "$H1"
if [ "$RC" -eq 0 ] && echo "$OUT" | grep -q "^SKIP:"; then
  pass "non-test diff skips"
else
  bad "non-test diff skips" "rc=$RC out=$OUT"
fi

# 2. Clean real test added -> PASS
cat >"$REPO/tests/Feature/CleanTest.php" <<'PHP'
<?php

final class CleanTest extends TestCase
{
    public function test_runtime_smoke_proves_content(): void
    {
        $this->get('/account')
            ->assertOk()
            ->assertSee('Account');
    }

    public function test_values(): void
    {
        $expected = 2;
        $actual = 1 + 1;
        $ok = true;
        $this->assertSame($expected, $actual);
        $this->assertTrue($ok);
    }

    public function test_chained_assertions_not_greedy(): void
    {
        $this->assertSame('a', $this->getValue())->assertSame('b', $this->getOther());
    }
}
PHP
git -C "$REPO" add tests/Feature/CleanTest.php
git -C "$REPO" commit -q -m "clean test"
H2="$(git -C "$REPO" rev-parse HEAD)"
run_scan "$H1" "$H2"
if [ "$RC" -eq 0 ] && echo "$OUT" | grep -q "^PASS:"; then
  pass "clean test passes"
else
  bad "clean test passes" "rc=$RC out=$OUT"
fi

# 3. addWarning -> warn-only exits 0, --strict exits 1
cat >"$REPO/tests/Feature/AddWarningTest.php" <<'PHP'
<?php

final class AddWarningTest extends TestCase
{
    public function test_warns(): void
    {
        $this->addWarning('route missing');
    }
}
PHP
git -C "$REPO" add tests/Feature/AddWarningTest.php
git -C "$REPO" commit -q -m "addWarning"
H3="$(git -C "$REPO" rev-parse HEAD)"
run_scan "$H2" "$H3"
if [ "$RC" -eq 0 ] && echo "$OUT" | grep -q "^WARN: .*\[add-warning\]"; then
  pass "add-warning warn-only"
else
  bad "add-warning warn-only" "rc=$RC out=$OUT"
fi
run_scan "$H2" "$H3" --strict
if [ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^FAIL: .*\[add-warning\]"; then
  pass "add-warning strict"
else
  bad "add-warning strict" "rc=$RC out=$OUT"
fi

# 4. self-assert & tautology -> warn-only exits 0, --strict exits 1
cat >"$REPO/tests/Feature/SelfAssertTest.php" <<'PHP'
<?php

final class SelfAssertTest extends TestCase
{
    public function test_self(): void
    {
        $x = 42;
        $this->assertSame($x, $x);
        $this->assertTrue(true);
    }
}
PHP
git -C "$REPO" add tests/Feature/SelfAssertTest.php
git -C "$REPO" commit -q -m "self-assert"
H4="$(git -C "$REPO" rev-parse HEAD)"
run_scan "$H3" "$H4"
if [ "$RC" -eq 0 ] && echo "$OUT" | grep -q "\[self-assert\]" && [ "$(echo "$OUT" | grep -c "^WARN: tests/")" -eq 2 ]; then
  pass "self-assert warn-only (2 hits)"
else
  bad "self-assert warn-only (2 hits)" "rc=$RC out=$OUT"
fi
run_scan "$H3" "$H4" --strict
if [ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^FAIL: .*\[self-assert\]"; then
  pass "self-assert strict"
else
  bad "self-assert strict" "rc=$RC out=$OUT"
fi

# 5. silent-catch (continue and return) -> warn-only exits 0, --strict exits 1
cat >"$REPO/tests/Feature/SilentCatchTest.php" <<'PHP'
<?php

final class SilentCatchTest extends TestCase
{
    public function test_swallowed(): void
    {
        foreach ([1, 2] as $i) {
            try {
                $this->get("/item/$i");
            } catch (Throwable $e) {
                continue;
            }
        }
        try {
            $this->get("/other");
        } catch (Exception $e) {
            return;
        }
    }
}
PHP
git -C "$REPO" add tests/Feature/SilentCatchTest.php
git -C "$REPO" commit -q -m "silent-catch"
H5="$(git -C "$REPO" rev-parse HEAD)"
run_scan "$H4" "$H5"
if [ "$RC" -eq 0 ] && [ "$(echo "$OUT" | grep -c "\[silent-catch\]")" -eq 2 ]; then
  pass "silent-catch warn-only (2 hits)"
else
  bad "silent-catch warn-only (2 hits)" "rc=$RC out=$OUT"
fi
run_scan "$H4" "$H5" --strict
if [ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^FAIL: .*\[silent-catch\]"; then
  pass "silent-catch strict"
else
  bad "silent-catch strict" "rc=$RC out=$OUT"
fi

# 6. status-only-smoke -> warn-only exits 0, --strict exits 1
cat >"$REPO/tests/Feature/StatusSmokeTest.php" <<'PHP'
<?php

final class StatusSmokeTest extends TestCase
{
    public function test_runtime_smoke_dashboard(): void
    {
        $this->get('/admin/dashboard')->assertOk();
    }
}
PHP
git -C "$REPO" add tests/Feature/StatusSmokeTest.php
git -C "$REPO" commit -q -m "status-only-smoke"
H6="$(git -C "$REPO" rev-parse HEAD)"
run_scan "$H5" "$H6"
if [ "$RC" -eq 0 ] && echo "$OUT" | grep -q "^WARN: .*\[status-only-smoke\]"; then
  pass "status-only-smoke warn-only"
else
  bad "status-only-smoke warn-only" "rc=$RC out=$OUT"
fi
run_scan "$H5" "$H6" --strict
if [ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^FAIL: .*\[status-only-smoke\]"; then
  pass "status-only-smoke strict"
else
  bad "status-only-smoke strict" "rc=$RC out=$OUT"
fi

# 7. Untouched legacy fake-green line in same file is ignored
python3 -I -B -c '
from pathlib import Path
p = Path("'"$REPO"'/tests/Feature/LegacyTest.php")
p.write_text(p.read_text().replace("1 + 1", "2 + 0"))
'
git -C "$REPO" commit -qam "edit unrelated clean line in LegacyTest"
H7="$(git -C "$REPO" rev-parse HEAD)"
run_scan "$H6" "$H7" --strict
if [ "$RC" -eq 0 ] && echo "$OUT" | grep -q "^PASS:"; then
  pass "untouched legacy fake-green ignored"
else
  bad "untouched legacy fake-green ignored" "rc=$RC out=$OUT"
fi

# 8. Commented-out tautology ignored
cat >"$REPO/tests/Feature/CommentTest.php" <<'PHP'
<?php

final class CommentTest extends TestCase
{
    public function test_comment(): void
    {
        // $this->assertTrue(true);
        # $this->addWarning('ignored');
        $this->assertSame(1, $this->countItems());
    }
}
PHP
git -C "$REPO" add tests/Feature/CommentTest.php
git -C "$REPO" commit -q -m "commented out"
H8="$(git -C "$REPO" rev-parse HEAD)"
run_scan "$H7" "$H8" --strict
if [ "$RC" -eq 0 ] && echo "$OUT" | grep -q "^PASS:"; then
  pass "commented-out lines ignored"
else
  bad "commented-out lines ignored" "rc=$RC out=$OUT"
fi

# 9. Bad --base ref -> exit 2
run_scan "does-not-exist-ref" "$H8"
if [ "$RC" -eq 2 ]; then
  pass "bad base exits 2"
else
  bad "bad base exits 2" "rc=$RC out=$OUT"
fi

# 10-17. Added lines are found in every changed test file, with the right numbers (log: unusualspace-crm-1593, 1594).
commit() { git -C "$REPO" add -A; git -C "$REPO" commit -q -m "$1"; git -C "$REPO" rev-parse HEAD; }
expect_only() { # <name> <expected "file:line [rule]" or ""> : the scan's findings are exactly this one line, or none
  local got; got="$(printf '%s\n' "$OUT" | sed -n 's/^WARN: \(.*:[0-9][0-9]* \[[a-z-]*\]\).*/\1/p')"
  if [ "$RC" -eq 0 ] && [ "$got" = "$2" ]; then pass "$1"; else bad "$1" "want '$2' got '$got' rc=$RC out=$OUT"; fi
}

# 10. A file marked -diff is scanned; an external diff tool or a textconv does not replace the text
printf 'tests/Feature/Dark*.php -diff\ntests/Feature/Conv*.php diff=conv\n' >"$REPO/.gitattributes"
git -C "$REPO" config diff.conv.textconv "true"
B="$(commit "attributes")"
printf '<?php\n$this->addWarning("x");\n' >"$REPO/tests/Feature/DarkTest.php"
H="$(commit "dark file")"
run_scan "$B" "$H"; expect_only "a -diff file is scanned" "tests/Feature/DarkTest.php:2 [add-warning]"
printf '<?php\n$this->addWarning("x");\n' >"$REPO/tests/Feature/ConvTest.php"
H2="$(commit "textconv file")"
GIT_EXTERNAL_DIFF=true run_scan "$H" "$H2"; expect_only "external diff and textconv are not used" "tests/Feature/ConvTest.php:2 [add-warning]"

# 11. An added line that starts with ++ is code, not a file header
printf '<?php\n++$n;\n++$n;\n$this->addWarning("x");\n' >"$REPO/tests/Feature/PlusTest.php"
B="$H2"; H="$(commit "plus plus")"
run_scan "$B" "$H"; expect_only "added ++ lines keep the numbering" "tests/Feature/PlusTest.php:4 [add-warning]"

# 12. "\ No newline at end of file" and a form feed do not shift the numbers
printf '<?php\n$a = 1;\n$b = 2;' >"$REPO/tests/Feature/EofTest.php"
B="$(commit "no newline at the end")"
printf '<?php\n$a = 1;\n$this->addWarning("x");\n$b = 3;\n$c = 1;\n' >"$REPO/tests/Feature/EofTest.php"
H="$(commit "newline added")"
run_scan "$B" "$H"; expect_only "no-newline marker keeps the numbering" "tests/Feature/EofTest.php:3 [add-warning]"
printf '<?php\n// a\fb\n$x = 1;\n$this->addWarning("x");\n' >"$REPO/tests/Feature/FeedTest.php"
B="$H"; H="$(commit "form feed")"
run_scan "$B" "$H"; expect_only "a form feed keeps the numbering" "tests/Feature/FeedTest.php:4 [add-warning]"

# A git setting that merges nearby hunks does not shift the numbers either
printf '<?php\n$a = 1;\n$b = 2;\n$c = 3;\n$d = 4;\n' >"$REPO/tests/Feature/NearTest.php"
B="$(commit "before two near changes")"
printf '<?php\n$a = 9;\n$b = 2;\n$c = 3;\n$this->addWarning("x");\n' >"$REPO/tests/Feature/NearTest.php"
H="$(commit "two near changes")"
git -C "$REPO" config diff.interHunkContext 9
run_scan "$B" "$H"; expect_only "merged hunks keep the numbering" "tests/Feature/NearTest.php:5 [add-warning]"
git -C "$REPO" config --unset diff.interHunkContext

# 13. Names git quotes, and names that look like a pathspec pattern
printf '<?php\n$this->addWarning("x");\n' >"$REPO/tests/Feature/ÖdemeTest.php"
B="$H"; H="$(commit "non-ascii name")"
run_scan "$B" "$H"; expect_only "a quoted name is scanned" "tests/Feature/ÖdemeTest.php:2 [add-warning]"
printf 'addWarning("x");\n' >"$REPO/tests/[id].test.js"
B="$H"; H="$(commit "brackets")"
run_scan "$B" "$H"; expect_only "a name with brackets is scanned" "tests/[id].test.js:1 [add-warning]"

# 14. A renamed test is scanned for its new lines only; a file moved into the tests is new as a test
{ printf '<?php\n$this->addWarning("old");\n'; for i in 1 2 3 4 5 6 7 8 9; do echo "\$line$i = $i;"; done; } >"$REPO/tests/Feature/BeforeTest.php"
cp "$REPO/tests/Feature/BeforeTest.php" "$REPO/app/Draft.php"; echo '$draft = true;' >>"$REPO/app/Draft.php"
B="$(commit "before the rename")"
git -C "$REPO" mv tests/Feature/BeforeTest.php tests/Feature/AfterTest.php
echo '$this->addWarning("new");' >>"$REPO/tests/Feature/AfterTest.php"
H="$(commit "rename")"
run_scan "$B" "$H"; expect_only "a renamed test: only the added line" "tests/Feature/AfterTest.php:12 [add-warning]"
B="$H"; git -C "$REPO" mv app/Draft.php tests/Feature/DraftTest.php
H="$(commit "move into tests")"
run_scan "$B" "$H"; expect_only "a file moved into the tests is new there" "tests/Feature/DraftTest.php:2 [add-warning]"

# 15. --repo may be a folder inside the repository
printf '<?php\n$this->addWarning("x");\n' >"$REPO/tests/Feature/SubTest.php"
B="$H"; H="$(commit "subfolder")"
ROOT_REPO="$REPO"; REPO="$ROOT_REPO/app"; run_scan "$B" "$H"; REPO="$ROOT_REPO"
expect_only "--repo inside the repository" "tests/Feature/SubTest.php:2 [add-warning]"

# 16. The summary counts only files that were read
printf '<?php\n$a = 1;\n' >"$REPO/tests/Feature/EofTest.php"
printf '<?php\n$ok = 1;\n' >"$REPO/tests/Feature/NewTest.php"
B="$H"; H="$(commit "one file only loses lines")"
run_scan "$B" "$H"
if [ "$RC" -eq 0 ] && echo "$OUT" | grep -q "^PASS: 1 changed test file(s) scanned" && echo "$OUT" | grep -q "1 without added lines"; then
  pass "a file without added lines is not counted as scanned"
  printf '<?php\n$this->addWarning("x");\n' >"$REPO/tests/Feature/NewTest.php"
  printf '<?php\n' >"$REPO/tests/Feature/EofTest.php"
  B="$H"; H="$(commit "a finding and a file that only loses lines")"
  run_scan "$B" "$H"
  if echo "$OUT" | grep -q "^WARN: 1 fake-green test pattern(s) in 1 changed test file(s); 1 without added lines"; then
    pass "the warning summary names it too"
  else
    bad "the warning summary names it too" "$OUT"
  fi
else
  bad "a file without added lines is not counted as scanned" "rc=$RC out=$OUT"
fi

# 17. silent-catch: "catch, return; otherwise fail" makes the test fail when nothing was thrown, so it is no finding.
# Everything else that swallows the exception still is one.
catch_case() { # <name> <extension> <expected line or ""> ; body on stdin
  local file="tests/Feature/Catch$((++CASES))Test.$2"
  { [ "$2" = php ] && echo '<?php' || echo '//'; cat; } >"$REPO/$file"
  B="$H"; H="$(commit "$1")"; run_scan "$B" "$H"
  expect_only "$1" "${3:+$file:$3 [silent-catch]}"
}
CASES=0
catch_case "catch, return, then fail" php "" <<'PHP'
function test_refused() {
    try { $act(); } catch (DomainException $e) { $this->assertSame('no', $e->getMessage()); return; }
    // nothing was thrown
    $this->fail('not refused');
}
PHP
catch_case "catch, continue, more catches, then fail" php "" <<'PHP'
function test_each() {
    foreach ($calls as $call) {
        try { $call(); } catch (AuthorizationException) { continue; } catch (Throwable $e) { $this->fail("other {$e}"); }
        self::fail('allowed');
    }
}
PHP
catch_case "fail right after the enclosing blocks" php "" <<'PHP'
function test_job() {
    if ($job) {
        if ($job->mine()) {
            // the job of this test
            try { $job->fire(); } catch (TransportException) { $job->release(); return; }
        }
    }
    $this->fail('no job');
}
PHP
catch_case "a javascript throw after the catch" js "" <<'JS'
it('refuses', () => {
  try { act(); } catch (e) { expect(e.message).toBe('no'); return; }
  throw new Error('not refused');
});
JS
catch_case "a javascript private field is not a comment" js "" <<'JS'
it('refuses', () => {
  try { act(); } catch (e) { this.#check(e); expect(e.message).toBe('no'); return; }
  throw new Error('not refused');
});
JS
catch_case "a RuntimeException around code without assertions" php "" <<'PHP'
function test_injected() {
    try { $this->pass($statement); } catch (\RuntimeException) { return; }
    $this->fail('did not stop');
}
PHP
catch_case "a loop that goes on after the catch" php "" <<'PHP'
function test_none_works() {
    foreach ($calls as $call) {
        try { $call(); } catch (DomainException $e) { continue; }
    }
    $this->fail('always red');
}
PHP
catch_case "Pest: test()->fail()" php "" <<'PHP'
it('refuses', function () {
    try { act(); } catch (DomainException $e) { return; }
    test()->fail('not refused');
});
PHP
catch_case "nothing fails after the catch" php 3 <<'PHP'
function test_quiet() {
    try { $act(); $this->assertTrue($x); } catch (DomainException $e) { return; }
    $this->assertSame(1, $y);
}
PHP
catch_case "the fail depends on a condition" php 3 <<'PHP'
function test_maybe() {
    try { $act(); } catch (DomainException $e) { return; }
    if ($strict) { $this->fail('not refused'); }
}
PHP
catch_case "a catch-all that checks nothing" php 3 <<'PHP'
function test_any() {
    try { $act(); } catch (\Throwable $e) { return; }
    $this->fail('not refused');
}
PHP
catch_case "a javascript catch that checks nothing" js 3 <<'JS'
it('refuses', () => {
  try { act(); } catch (e) { return; }
  throw new Error('not refused');
});
JS
catch_case "the fail belongs to another function" php 3 <<'PHP'
function test_nested() {
    function helper() { try { act(); } catch (DomainException $e) { return; } }
    $this->fail('always');
}
PHP
catch_case "an outer catch swallows the fail" php 4 <<'PHP'
function test_outer() {
    try {
        try { $act(); } catch (DomainException $e) { return; }
        $this->fail('not refused');
    } catch (\Throwable $e) { Log::info($e->getMessage()); }
}
PHP
catch_case "an outer RuntimeException swallows PHPUnit's own failure" php 4 <<'PHP'
function test_outer_runtime() {
    try {
        try { $act(); } catch (DomainException $e) { return; }
        $this->fail('not refused');
    } catch (RuntimeException $e) { }
}
PHP
catch_case "an outer javascript catch swallows the fail" ts 4 <<'JS'
it('refuses', async () => {
  try {
    try { await act(); } catch (e) { expect(e.code).toBe(1); return; }
    expect.fail('not refused');
  } catch (err) { console.log(err); }
});
JS
catch_case "an outer finally returns over the fail" php 4 <<'PHP'
function test_outer_finally() {
    try {
        try { $act(); } catch (DomainException $e) { return; }
        $this->fail('not refused');
    } finally { return; }
}
PHP
catch_case "return inside a loop leaves the other rounds unchecked" php 4 <<'PHP'
function test_every_input() {
    foreach (['', 'x', null] as $bad) {
        try { $act($bad); } catch (InvalidArgumentException $e) { return; }
    }
    $this->fail('every input must be refused');
}
PHP
catch_case "a RuntimeException around an assertion" php 3 <<'PHP'
function test_swallows() {
    try { $this->assertNull($act()); } catch (\RuntimeException $e) { return; }
    $this->fail('not refused');
}
PHP
catch_case "a variable named expected is no check" js 3 <<'JS'
it('refuses', async () => {
  try { await act(); } catch (e) { console.log(expected.name, e); return; }
  throw new Error('not refused');
});
JS
catch_case "the fail belongs to code outside the helper" ts 3 <<'JS'
async function probe({ page }) {
  try { await page.act(); } catch (e) { expect(e).toBeTruthy(); return; }
}
throw new Error('always');
JS
catch_case "a method of an object is a function too" js 4 <<'JS'
const helper = {
  probe({ page }) {
    try { page.act(); } catch (e) { expect(e).toBeTruthy(); return; }
  }
}
throw new Error('always');
JS
catch_case "javascript without semicolons" js "" <<'JS'
it('refuses', async () => {
  const page = await open()
  try { await page.act() } catch (e) { expect(e.code).toBe(1); return; }
  throw new Error('not refused')
})
JS
catch_case "a throw in the code under test is no assertion" php "" <<'PHP'
function test_rethrown() {
    try { Outcome::at(static fn (): never => throw $thrown); } catch (\Throwable $e) { $this->assertSame($thrown, $e); return; }
    $this->fail('the call threw');
}
PHP
catch_case "the try returns when nothing is thrown" js 3 <<'JS'
it('refuses', async () => {
  try { return await act(); } catch (e) { expect(e).toBeInstanceOf(E); return; }
  throw new Error('not refused');
});
JS
catch_case "the try goes on to the next round when nothing is thrown" php 4 <<'PHP'
function test_rounds() {
    foreach ($calls as $call) {
        try { $call(); continue; } catch (DomainException $e) { $this->assertSame('no', $e->getMessage()); continue; }
        $this->fail('never reached');
    }
}
PHP
catch_case "an assertion in the try that the catch accepts" php 3 <<'PHP'
function test_weak_check() {
    try { $this->assertNull($act()); } catch (\Exception $e) { $this->assertNotNull($e); return; }
    $this->fail('not refused');
}
PHP
catch_case "an assertion in a javascript try" ts 3 <<'JS'
it('refuses', async () => {
  try { expect(await act()).toBeNull(); } catch (e) { expect(e).toBeDefined(); return; }
  throw new Error('not refused');
});
JS
catch_case "an outer catch that checks but does not throw again" ts 4 <<'JS'
it('refuses', async () => {
  try {
    try { await act(); } catch (e) { expect(e.code).toBe(1); return; }
    expect.fail('not refused');
  } catch (err) { expect(err).toBeDefined(); }
});
JS
catch_case "an outer catch around a callback and a switch" ts 5 <<'JS'
it('refuses', async () => {
  try {
    await test.step('s', async () => { switch (kind) { case 1:
      try { await act(); } catch (e) { expect(e.code).toBe(1); return; }
      expect.fail('not refused');
    } });
  } catch {}
});
JS
catch_case "a loop without braces" js 3 <<'JS'
it('refuses', async () => {
  for (const bad of inputs) try { await act(bad); } catch (e) { expect(e.code).toBe(1); return; }
  expect.fail('every input must be refused');
});
JS
catch_case "an outer catch that throws again" php "" <<'PHP'
function test_rethrow() {
    try {
        try { $act(); } catch (DomainException $e) { return; }
        $this->fail('not refused');
    } catch (\Throwable $e) { $this->cleanUp(); throw $e; }
}
PHP
catch_case "a named exception under an Exception or Error folder" php "" <<'PHP'
function test_qualified() {
    try { $act(); } catch (\GuzzleHttp\Exception\ClientException | \App\Error\Declined $e) { return; }
    $this->fail('not refused');
}
PHP
catch_case "a finally that returns hides the fail" php 3 <<'PHP'
function test_finally() {
    try { $act(); } catch (DomainException $e) { return; } finally { return; }
    $this->fail('never reached');
}
PHP

echo "test-authenticity: ok=$ok fail=$fail"
[ "$fail" -eq 0 ]
