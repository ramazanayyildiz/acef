# Benimseme

Bir uygulama yöntemi dört adımda alır. Hiçbiri çalışma zamanı bağımlılığı eklemez; dosyalar uygulamanın deposuna kopyalanır ve orada sahiplenilir. Hangi sürümün alındığı `slice-method.json` → `method_version`'da, hangi yığın profilinin kullanıldığı `stack_profile`'da yazar.

1. **Şablonlar.** `templates/slice/` → `<app>/docs/slices/_templates/` (ya da projenin dilim dizini). `invariants-skeleton.md` → `<app>/docs/slices/_invariants.md` olarak doldurulur; ilk değişmezler projenin zaten tekrar ettiği kabul metinlerinden çıkar. `module-CLAUDE.md` modüllü projelerde her modüle (yığın adaptörünün doldurulmuş sürümü varsa o).
2. **`slice-method.json`.** `docs/slice-lane/examples/slice-method.example.json`'dan: `{{project}}`, dilim/kanıt dizinleri, gate komutları (`{{test_command}}`, `{{static_analysis}}`, `{{boundary_check}}`, `{{standards_check}}`), kritik postmerge seti, hat portları ve DB kalıbı, sıcak dosyalar, salt okunur taranacak host depolar, `stack_profile`. Şemalar: `schemas/slice-method.schema.json`, `schemas/stack-profile.schema.json`.
3. **Kapı.** `scripts/slice/gate.sh` → `<app>/scripts/gate.sh`, `scripts/slice/standards-check.sh` (+ yığının `standards/rules.example.json` → `rules.json`, birleştiricinin ölçtüğü `baseline.txt`), varsa yığının sınır bekçisi. Geliştirici ve inceleyici kendi worktree'sini argüman verir; CI aynı komut listesini koşabilir.
4. **Kayıt.** `docs/backlog.md` (B<n> tablosu: ID | Kaynak | Önem | Madde | Durum), günlük `docs/STATUS-<tarih>.md`, `interventions.json`. Kapanış notları `templates/slice/closing-note.md` alanlarıyla yazılır ki `scripts/slice/metrics.py` okuyabilsin.

Kaynak projelerin 2026-10-19'daki benimseme durumu (hangi parça zaten vardı, ne eksikti) kaynak kaydıdır: `SOURCES.md` → "Adoption status at import".

## Adopt in a new stack

The core (`method/SLICE_LANE.md`, `templates/slice/`, `schemas/`, `docs/slice-lane/`, `scripts/slice/`) names no
language, framework, or tool. A stack is added as an adapter under `stacks/<stack>/`; nothing in the core changes.

1. **Create the adapter directory.** `stacks/<stack>/` with a `README.md` that lists each file, what it does, and where
   it is copied in an application. Use an existing adapter as the model.
2. **Write `stacks/<stack>/profile.json`** against `schemas/stack-profile.schema.json`: `stack`, `profile_version`, and
   `placeholders` with the four required keys — `test_command`, `static_analysis`, `boundary_check`,
   `standards_check` — plus every optional key the core templates and the core example use (`{{route_list}}`,
   `{{app_shell}}`, `{{migrate_roundtrip}}`, `{{browser_smoke}}`). Keys are lower snake_case. A stack without a
   boundary checker or type checker says so with a command such as `true` and a sentence in `description`; it never
   leaves a key empty. The gate resolves every command before running any: an undefined or empty key, a key that is
   not lower snake_case, or a `{{…}}` left after expansion exits 2. If the stack's runtime prints its own "file not
   found" wording, add it to `"standards": {"tool_error_patterns": [...]}` so a missing linter FAILs instead of
   counting 0. List the stack's toolchain in `"selfcheck": {"requires": [...]}`.
3. **Add the stack's checks.** `stacks/<stack>/standards/rules.example.json` for the core engine
   `scripts/slice/standards-check.sh` (line checks, counters, command counters for the stack's linters), a baseline
   example, and a boundary checker if the stack has modules. Write `stacks/<stack>/checklist-commands.md` with the
   stack's command for every review-checklist row that has a `{{…}}` or `<…>` pattern (B1–B2, C1–C9, D2–D3) and for
   the dev-report self-check rows. Optionally add a filled-in `templates/module-CLAUDE.md`. The review call
   (`scripts/slice/codex-review.sh`) is part of the core; an adapter does not need its own.
4. **Add a gate wrapper and examples.** `stacks/<stack>/gate.sh` runs the core gate with
   `--profile <adapter>/profile.json`; `stacks/<stack>/examples/slice-method.example.json` shows the gate commands
   built from the placeholders, with `"stack_profile": "scripts/stack-profile.json"`.
5. **Add self-tests and run the lane's gate.** `stacks/<stack>/tests/test-*.sh` (profile fills the four keys, the
   wrapper expands them in a throwaway repo, each checker fails loudly on a seeded violation). Then
   `bash scripts/slice/selfcheck.sh --stack <stack>` must print `SELFCHECK PASS`. Without `--stack`, selfcheck
   always runs the core checks (syntax, templates, core self-tests, metrics fixture, neutrality scan) and runs an
   adapter's checks only when every command in its `selfcheck.requires` answers `--version`; otherwise it prints
   `SKIP stack <name>` and does not fail, so a machine without one stack's toolchain still passes. `--stack <name>`
   forces that adapter (a missing prerequisite then FAILS). The neutrality scan fails if the core names a stack, a
   stack's tools, or a source project outside `SOURCES.md` and the section below; `--scan-only` runs just the scan.

In an application: copy the core files (steps 1–3 of "Benimseme" above), then `stacks/<stack>/profile.json` →
`<app>/scripts/stack-profile.json` and the adapter files listed in the adapter's `README.md` / `profile.json`
→ `files`.

## Slice tour pilot (2026-11-05)

Slice tours (`method/SLICE_LANE.md` step 3b) start as a pilot on one host: the one whose stack profile already has a
verified headless-browser launch recipe. Run them on its next three qualifying slices (HAFİF and TAM if both occur),
with the code review and the tour independent and reconciled before the verdict. Measure setup failures, coverage
completion, confirmed defects the scripted evidence missed, false or duplicate findings, cost (setup, tour and triage
minutes; tokens) and merge delay (`scripts/slice/metrics.py` prints the tour line). Review after seven days; fewer than
three qualifying slices is an insufficient sample, not a success. Another host joins only after its launch recipe,
synthetic accounts, isolated data and suppression of external effects (mail, SMS, payments) are verified. A mobile host
needs a simulator adapter with native interaction evidence (`Viewports: native: <simulator>`); browser CDP ports and web
viewport sizes are not prerequisites there.

## Stage tour before a promotion (2026-12-23)

`tour.py stage` arrives with the normal kit update; a host then does three things once:

1. Write the case list, a Markdown file with one table row per case and the id in the first column `ID`, and name it in
   `slice-method.json` → `"stage_tour_cases": "<path>"`. The file holds such tables only: any other line with a `|`
   (another table, a row after a blank line or without its leading `|`) is a FAIL that names the line, unless it stands
   in fenced code or an HTML comment. An update never edits `slice-method.json`.
2. Give the next stage tour the rules in `templates/slice/user-goal-tour.md` ("Aşama turu"): one throwaway database per
   tester, a verdict per case, a backlog id next to everything but `PASS` and `FAIL P1`–`P4`, and the `Tour date:` line.
3. Call `python3 -I scripts/tour.py stage <report.md>` in the step that merges the integration branch into `main` and in
   the release step, and stop on any exit code but 0. Do not add it to `gate.commands`: every slice gate would then need a
   fresh tour. A host with its own gate script calls it from its own promotion script; `route.py` must sit next to
   `tour.py`.

Until step 1 is done the slice gates run as before and `tour.py stage` answers FAIL. Until step 3 is done nothing stops.

Not checked, so the coordinator answers for it: whether the date is true, whether the case list is complete, whether a
browser was really used, whether the backlog id exists, and whether each tester had an own database.

## Test scope from the diff (2026-12-26)

The gate can ask `route.py` which tests the diff needs (`method/SLICE_LANE.md`, "Test budget"). A gate called without
`--base` runs as before and prints `SCOPE none derived`. The updated templates do pass `--base`: in a host that has not
done the steps below, such a call stops (exit 2) when `route.py` is missing and fails a diff with only documents (step 4).
Leave `--base` and `--stage` out until the steps are done.

1. **Scripts.** `gate.sh` and `route.py` of the same ACEF version, next to each other. A host with a hand copy re-copies
   both. A wrapper that starts the gate, also on another machine, must pass `--base`, `--stage`, `--scope` and `--reason`
   through, and the base commit must exist in the clone it runs on.
2. **Risk paths** (`routing.risk_paths`, stack profile or `slice-method.json`). With none configured every code diff is
   `full`, because the risk cannot be judged.
3. **Test map** (`routing.test_map`, `routing.test_map_fallback`). Selectors are what the test command accepts, usually
   file or folder paths. Map shared test helpers and fixtures too: an unmapped changed test file selects only itself.
   A deleted file needs an entry like any other; without one it adds the fallback. The fallback is a wider set, for
   example the folder with the unit tests, not the whole suite. A fallback file that the diff deletes does not count. Without a fallback a deleted test file means `full`.
4. **Commands.** Give each entry in `gate.commands` its `scopes`. Without the key it runs in `affected` and `full`.

   ```json
   { "name": "tests", "run": "{{test_command}}", "scopes": ["full"] },
   { "name": "tests-affected", "scopes": ["affected"],
     "run": "while IFS= read -r t; do {{test_command}} \"$t\" </dev/null || exit 1; done < \"{affected_tests_file}\"" },
   { "name": "standards", "run": "{{standards_check}}", "scopes": ["docs", "affected", "full"] }
   ```

   At least one command needs `docs`, else a diff with only documents fails the gate. `{affected_tests_file}` is the path
   of a file with one selector per line. The names come from the diff: read the file line by line, as above, and never
   put its content on a command line with `$(cat …)`. The loop starts the test command once per selector; a runner that
   reads a list file is faster. A path reaches the command as one piece of data, whatever is in it, with or
   without quotes around the placeholder and also in a `bash -c` script. A path with a special character in a command whose
   quoting the gate cannot follow (`$'it\'s'`) is a FAIL `not run`, with the reason. Not covered: text that gets to a shell in
   another way (`ssh`, `su -c`, `make`, a variable, a pipe into `sh`). Use plain folder names there.
5. **Callers.** `--stage dev` for the developer, the reviewer, the clean-tree re-run and after the merge
   (`--base <merge>^1`); `--stage integration` on the final head before the merge. Commit first: a derived scope on a
   dirty tree is refused, also with `--allow-dirty`.
6. **Switch it on:** `"gate": { "require_scope": true }`. From then on a call without `--base` is a usage error (exit 2).
   A nightly full run through this gate passes the commit of the last nightly as base, `--stage integration --scope full` and a
   reason. It is counted like every other; raise `detectors.thresholds.full_runs.max_above` (3 in 7 days) by that number.

What a document is comes from `routing.docs_paths` (default `docs/`, `.md`, `.txt`). These count as code all the same:
dependency and build lists named `.txt`, submodule entries, and a file on a risk path that only its name or ending makes a
document, outside a documents folder (`src/pay/rates.txt`). An `.md` file stays a document. A host whose text files on a
risk path really are documents adds a pattern that names their folder, for example `^src/pay/notes/`. Files left out of the
size count (`exclude_paths`, for example lock files) count here.

A diff that changes the slice config, the stack profile, `route.py` or `gate.sh` is `full` at integration. So the change
that sets this up runs the full suite once. The scripts and the config still come from the changed tree then: a diff that
turns the suite command into `true`, or takes the rule out of `gate.sh`, is not stopped. To measure such a change by the
old rules, start the gate from a checkout of the merge target (`<mt>`) and give it that config:

```bash
env -u SLICE_STACK_PROFILE <mt>/scripts/gate.sh --config <mt>/slice-method.json --base <merge target> --stage integration <tree>
```

- **The merge target must already know scoped calls.** An older `gate.sh` refuses `--base` with exit 2. Then run its own full
  gate: `env -u SLICE_STACK_PROFILE <mt>/scripts/gate.sh --full --config <mt>/slice-method.json <tree>`.
- **Clear `SLICE_STACK_PROFILE`, as above, or pin the profile** with `--profile <mt>/<profile>`. The variable wins over the
  profile that the config names, and a profile from the changed tree can turn the test command into `true`.
- **This protects the list of commands, not what they run.** A command such as `sh run.sh` still runs the `run.sh` of the
  changed tree. A reviewer reads changes to such scripts.

Two gates at the same time in one tree keep their scope and selectors apart, but they write the same
`.tmp/gate/<name>.log`. The check for "zero tests ran" reads that log, so give each its own `GATE_LOG_DIR`, inside a
folder that `.gitignore` covers or outside the tree.

Not checked: whether the base, `--config` and `--profile` are the right ones (the base is printed and logged), and what a
reason says: `TODO TODO` passes. A scope that is `full` only because the config cannot tell
(no risk paths, no fallback) is due, so it is not counted as needless.

## Laravel profile

Reference adapter: `stacks/laravel/` (profile with PHPUnit, PHPStan, `check-module-boundaries.php`, Laravel standards
rules). Its `README.md` lists every file and where it goes; `checklist-commands.md` holds the checklist B–D commands.
