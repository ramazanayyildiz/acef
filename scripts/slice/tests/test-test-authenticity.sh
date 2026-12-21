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

echo "test-authenticity: ok=$ok fail=$fail"
[ "$fail" -eq 0 ]
