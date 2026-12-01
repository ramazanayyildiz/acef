# Laravel tests that fail when the operation fails

This is a practice note, not a rule (Ram, 2026-12-02: "bilgi olarak"). No gate, detector, checklist item or alert
checks it.

**Why:** from 16 Nov to 2 Dec 2026 the CRM and B2Press logs record 102 entries, about 2,600 minutes, where a test stayed
green although the operation it covered had failed (retro review 2026-12-02, astra2 row 1). Three causes recur. Each
has a cheap counter that replaces an assertion the developer already writes.

Evidence ids are entries in the central ACEF feedback log (`acef-note`).

## 1. Money and permission refusals: assert the signal and the exact rows

A refusal test that checks a count or a message still passes when the refused call changes a row. In
`unusualspace-crm-630` a refusal probe checked only the message and a row count. A committed change to a line's amount
passed, and two mutants survived.

- **Assert the refusal signal itself**, for example:
  - the status code (`assertForbidden()`);
  - the exception class;
  - the validation key.

  "Some error" is not enough.
- **Compare every row the operation can write, before and after, with all columns.**
  - Include `updated_at`.
  - Include the side tables: adjustments, ledger, audit.
  - In `unusualspace-crm-635`, the row comparator was lenient by construction: it ignored `updated_at`, dropped
    inserted rows' timestamps and left out the adjustments table. It cost a third test-only review round.

```php
public function test_a_clerk_cannot_void_a_paid_invoice(): void
{
    $invoice = Invoice::factory()->paid()->has(InvoiceLine::factory()->count(3), 'lines')->create();
    $before = $this->writableRows($invoice);

    $this->actingAs(User::factory()->clerk()->create())
        ->post(route('invoices.void', $invoice))
        ->assertForbidden();                                    // the refusal signal, not "an error happened"

    $this->assertSame($before, $this->writableRows($invoice));  // nothing moved, in any column
    // Replaces: ->assertSessionHasErrors(); $this->assertSame(3, InvoiceLine::count());
}

/** Every row the void can write, all columns, in a fixed order. */
private function writableRows(Invoice $invoice): array
{
    $rows = fn (string $table, string $key) => DB::table($table)->where($key, $invoice->id)->orderBy('id')
        ->get()->map(fn ($row) => (array) $row)->all();

    return [
        'invoices' => $rows('invoices', 'id'),
        'invoice_lines' => $rows('invoice_lines', 'invoice_id'),
        'invoice_adjustments' => $rows('invoice_adjustments', 'invoice_id'),
    ];
}
```

## 2. When a later step can produce the same end state, assert at the original operation

A later command, job, retry or backfill may produce the same result. An assertion placed after it cannot tell which
step did the work.

In `unusualspace-crm-586`, a billing line was asserted only after a later `--date` backfill run. That backfill could
itself have written the line that the test credited to the regular run.

The fix is to assert right after the operation that should produce the outcome: `billing:run`, then the assertion, then
the backfill. If the later step matters, also assert that it added nothing, for example with `assertDatabaseCount`.

## 3. Erasure and cleanup: seed a recognizable value first

A test that proves a row is gone also passes when the row never existed.

In `b2press-666`, a green erasure contract test was logged as cover for new assistant tables. Its fixture seeded no
assistant row, and it scanned only tables with a direct foreign key to users. The reviewer found that an erased
person's assistant texts stayed for 30 days.

The fix:

1. Seed a unique value in each table the test claims to cover.
2. Assert the value is there.
3. Erase.
4. Assert the value is gone.

A contract test that loops over tables fails on a covered table with no seeded row; it never skips that table.

```php
public function test_erasure_removes_the_persons_assistant_messages(): void
{
    $person = User::factory()->create();
    $marker = 'erase-me-'.Str::uuid();
    AssistantMessage::factory()->for($person)->create(['body' => $marker]);
    $this->assertDatabaseHas('assistant_messages', ['body' => $marker]);     // the seed exists

    app(ErasePerson::class)->handle($person);

    $this->assertDatabaseMissing('assistant_messages', ['body' => $marker]);
}
```

The model, route and table names are examples, not code from either project.
