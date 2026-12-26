# ACEF Slice Lane (v3) — the default for attended single-team work

> Status: owner decision 2026-10-20 (METHOD-02: "ACEF'i güncelle, yeni repo açmak yerine"), merged to `main`, tag
> `v3.0.0-alpha`. Capability record: `docs/ai/capabilities/slice-lane.json` (`specified`: documented, with standalone
> self-tested scripts; the `/acef` front door selects it in prose, but no installer, hook, or validator routes to or
> enforces it).
> Source: slice-method `2a3ba48` (tag `v0.1.1` = `3951843` plus the METHOD-01 review records), imported unchanged
> at `v3.0.0-alpha`, then split (ACEF-NEUTRAL-01) into a stack-neutral core and stack adapters under `stacks/`.
> Source projects, commits, and short names (REB, CRM, JKM, LL, PLT, SES): `docs/slice-lane/SOURCES.md`.

The Slice lane is the development flow distilled in a source project (REB) after the heavy ACEF flow was retired there
for attended work on 2026-10-07, adopted by a second project (CRM), and run by the coordinator in the 2026-10-19
session (PLT). It is a set of templates, a few scripts, and rules. It has no runtime dependency, no typed run state, no
orchestration engine, and no stack: test, analysis, boundary, and standards commands are the placeholders
`{{test_command}}`, `{{static_analysis}}`, `{{boundary_check}}`, `{{standards_check}}`, filled by a stack profile
(see "Stack profiles"). The full Turkish source text is `docs/slice-lane/README.md`; this page is the English canonical
summary with acef paths.

## Why this lane exists

The source project's evaluation report (REB `observations/ACEF_EVAL_REPORT.md`, commit `056662ba2`, "Nihai yargı",
2026-10-08) measured ACEF against a native flow on the same product:

- Product quality was equal: 7/7 ACEF slices PASS (one after a REVISE round); both native comparison candidates PASS.
- ACEF caught 1 real defect in 7 slices (P03-EDIT-03: typed evidence re-run on a clean tree exposed a flaky race test).
  The rule behind that catch — re-run the evidence on a clean tree with the recorded command — needs no ACEF machinery
  and is kept here.
- The defects were found by the independent reviewer, mutation tests, the real-browser matrix, and the user checkpoint.
- Cost: ~10–20 min and ~0.3M tokens of admission plus closeout per slice, control commits ≥ product commits, 162
  friction items, 70+ manual interventions; 1.72× developer tokens on P03-LIST-01 (Codex client, single data point).
- Limits: one product, one team, one model family, small sample, interrupted sessions in the timings; escaped defects
  were not measured.

This matches the v2 status in `README.md`: the v1 quality edge did not replicate, and the value of the v2 controls lies
in unattended, multi-session, or multi-worker regimes (`method/CONTROL_RATIONALE.md`, "Worker scope" and "Evidence
manifests, runner proof, and gate verdicts" in the pricing model: a skeptical re-run is the stronger backstop when an
observer is present).

## Lane selection

| Situation | Lane |
|---|---|
| Attended single-team work: an owner or coordinator is present, writes the slice, and runs the clean-tree re-run | **Slice lane** (this page), TAM or HAFİF review class by domain |
| Unattended or asynchronous delivery, multi-session work without a standing coordinator, multi-worker fan-out that must be audited later | v2 lanes, unchanged: ACEF Fix / Standard / Full + Baseline or Guarded (`method/DELIVERY_RULES.md`) |

Risk does not move work out of the Slice lane. Money, permissions/tenant, state transitions, migrations, and security
select the **TAM** review class, which raises the review dose (below). Moving attended work to a v2 lane is an owner
decision; nothing promotes automatically. The lane sits beside admission (owner decision 2026-10-20): it does not go
through ACEF admission, typed approvals, `acef-next` model binding, or the Fix counters. Truly tiny contained work still
takes the native short-circuit of `AGENTS.md`; the Slice lane starts where that ends (see "Reconciled v2 statements").

### Sizing from the diff, not the name (owner decision 2026-10-25)

Agents repeatedly sized work by its title ("theme polish" became a slice for a three-line change) and applied full
ceremony to tiny fixes, although the rule already allowed a short path. Sizing is therefore a recorded, fact-based
decision, not a judgement call:

1. **Intake card** (`templates/slice/intake-card.md`): before any work the agent records six facts — expected files
   and directories; money; permissions/tenant; personal data; schema/migration/lock or race path; reversibility.
   Facts only, no recommendation.
   **Claim before dispatch (R-4, 2026-11-08):** the coordinator marks the work item in the host's one shared place
   (for example a merge-queue or plan row) and runs `route.py card <card> --work-id <ID>`, which stops with
   CLAIMED when a branch or worktree already carries the id; an open PR (`gh pr list --search <ID>`) stops it too. A
   second session that finds a claim asks the owner instead of starting. Work that allocates a shared id range
   (batch numbers, migration row ids; 2026-11-22) claims the range in the same place: the highest used value is read
   at allocation time and the range is written on the claim row; a row already holding the range stops the work.
   **Invariant inventory (2026-11-22):** when the ruling states an invariant ("never", "no X while Y", "every
   caller", "last X", a lock order, a scanner or guard rule), the coordinator sets `Değişmez: evet` on the card and
   lists the whole class before the dev brief: one row per writer, creator, path or input class, each with its
   `file:line` and the test that pins it. `route.py card` refuses a `Değişmez: evet` card without that inventory.
   A scanner or guard rule (`evet, tarayıcı`) names its negative corpus, committed in round 1. Rounds that each found
   "the next path" were the costliest review pattern; R-6 caps them, this prevents them.
2. **Route** from the facts with the routing table, not from the task name. Any risk fact → TAM; no risk fact and a
   small, single-surface, reversible change → **native** (no slice, no ACEF state, focused verification only);
   otherwise HAFİF. The decision is one visible line before work starts — `Yol: native | HAFİF | TAM — <reason>` —
   so the owner can overrule it.
3. **The route sets the ceremony.** Reviewer count, test scope (docs-only checks / affected tests and neighbours /
   full suite at checkpoints), required evidence files and documents are derived from the route through
   `method/control-dosing.json`, not chosen per task. A lighter route must reach the test runner too: a docs-only
   closing needs no application test. The gate does not take the test scope from its caller: it derives it from
   the diff, refuses less, and wants a written reason for more ("The gate takes its test scope from the diff" below). **Evidence ceiling (R-7, 2026-11-08):** `sliceEvidence` there lists the
   files each route needs and no others; a later review round writes only its `review-r<n>.md` and puts its re-runs and
   mutations in a `## Delta r<n>` section of it. `metrics.py` reports docs+evidence : code lines per merge (tests
   excluded); the `evidence_ratio` detector alerts above 3:1.
4. **The diff confirms the route.** Before merge the actual diff is classified with the same facts (the A7 triage
   questions of `templates/slice/review-checklist.md`). A diff that needs a heavier route than declared stops and is
   re-routed; a heavy route on a trivial diff is reported as over-ceremony. Every route decision and correction is
   logged, so sizing errors become measurable.

### Test budget (owner decision 2026-10-25)

Two hosts arrived at the same rules independently, after running the full suite 2–4 times per slice: every
incident added a full run and none was ever removed. How much testing runs, who runs it and when is part of the
method, not a per-host habit:

| Stage | Runs | Full suite |
|---|---|---|
| Developer, while iterating | affected tests (the slice's classes and pins) + the slice's browser scripts | not due |
| Developer, before review | affected + the touched module's tests + the slice's race tests when a lock path is touched + the **contract set** on the final head | not due |
| Reviewer | own focused tests, mutations, the slice's race tests | not due |
| Integration, TAM | one full suite on the final head **merged with current main**, before the merge lands | once per merge, or once per **merge batch** (see below) |
| Integration, HAFİF | affected tests; one full suite per batch | once per batch |
| Nightly on main | full suite + full race + all browser scripts; compared with the previous night | once a day |

"Not due" means: this stage does not need a full suite. Whoever wants one anyway writes the reason, and the run is
counted (owner decision 2026-12-26).

- **Contract set** (`slice-method.json` → `contract_tests`): a short host-defined list of cross-cutting tests
  (authorization matrix, event/listener registration, audit contract, architecture). A slice touching those areas
  runs the set on its final head. Before, hosts ran a full suite per review round for this.
- **Selection by script, not by judgement.** The affected tests come from a script that maps changed files to tests.
  An unmapped application file makes it fall back to a wider set ("run more", never "run less").
- **The gate takes its test scope from the diff** (owner decision 2026-12-26; table: `sliceTestScope` in
  `method/control-dosing.json`). `gate.sh --base <merge target> --stage dev|integration <tree>` asks the `route.py`
  next to it: only documents changed → `docs` (no application test), no risk fact → `affected`, a risk fact → `full`.
  - `--stage dev` owes at most `affected`: developer, reviewer, clean-tree re-run, and post-merge with
    `--base <merge>^1`. `--stage integration` owes the derived scope: the run on the final head before the merge.
  - A changed or deleted file without a `routing.test_map` entry adds `routing.test_map_fallback`. Without a fallback, or
    when the diff deletes every entry of it, the scope is `full`, and a `dev` gate that has to select tests stops (exit 2)
    and names the file to map.
  - A submodule entry is no document. Neither is a file on a risk path that only its name or ending makes a document,
    outside a documents folder (`src/pay/rates.txt`); an `.md` file stays one.
  - A diff that changes what decides the scope is `full`: the slice config, the stack profile, `route.py`, `gate.sh`.
  - Less than what is due is refused. More (`--scope full`, or `--full`) needs `--reason "<text>"`, at every stage: the
    one full suite of a HAFİF batch and a nightly run through this gate give theirs. The gate checks the form of the
    reason only: two words of two or more letters, not counting text in `<…>`. `TODO TODO` passes; the retro shows it.
  - Each run is logged in `<git common dir>/acef/gate-runs.jsonl`. The `full_runs` detector and the weekly retro count
    the full runs above what was due, with their reasons. A run counts when a command that runs only in `full` started.
    Runs on another machine are not in this file.
  - The rule covers a host only after it sets it up (`docs/slice-lane/adoption.md`, "Test scope from the diff"). Without
    `--base` the gate runs as before and prints that no scope was derived; `gate.require_scope: true` refuses that.
  - Incident: the rule was text only, and in both hosts that use this gate the light gate ran the whole suite. Cost:
    about half a second per gate (measured 2026-12-26), and a test map per host. Review date: 2027-01-23, with the counts of
    the retro.
- **Merge batch (TAM).** Several TAM PRs that have each passed review may land together:
  - one full suite runs on the **combined head**: current main plus every PR in the batch, merged in the intended order;
  - the PRs then merge back-to-back in that order, with nothing else merged in between;
  - that single run covers every PR in the batch.
  - If anything else lands on main first, or a PR changes after the run, the run no longer counts: run it again on the new combined head.
- **Speed work reuses a comparable baseline (R-3, 2026-11-08).** A slice that makes tests or a runner faster links the
  latest comparable nightly or full-suite report as its "before" measurement (slice "Boyut ve derinlik" line). A new
  baseline run on the shared runner is allowed only when the environment or the test scope changed, and the slice
  says which. The "after" measurement stays. Comparable means the same host class and load band, read as the median
  of the report's runs. A baseline the design requires (for example parity runs) is carried into the dev brief as a
  named exception, so a "no full run" brief does not drop it (2026-11-22). The slice records
  `Baseline: <report link> | new run: <reason>`.
- **Reviewers owe no full suite**, in any review round. A review round re-runs focused tests, mutations, the slice's race tests and the contract set; the one full run that is due is the integration run. A reviewer who wants one anyway writes the reason, and the run is counted.
- **Why TAM keeps a pre-merge full run:** a conflict between two merges is caught before money or data code reaches
  main, not the next morning. For HAFİF work, the nightly run catches it.
- **Run the suite on the production OS at least nightly.** One host's first Linux run exposed three macOS-only test
  assumptions: directory order, a missing CLI tool, and an unfaked outbound call.

### Outcome first (owner decision 2026-10-25)

Work is planned around **outcomes the owner can try** (for example: create project → create task → assign →
complete → persisted), not around prerequisite slices. Slices are the internal parts of an outcome:
- Prerequisites ship with the first outcome that needs them, not as a long chain of separately packaged slices.
- The real user journey is tried in a real browser early, before extensive backend proof.
- Affected checks run during development; the full gate and independent review run at integration points.
- The progress record shows usable outcomes first and infrastructure progress separately.

### Screens are for the end user (owner decision 2026-10-27)

Full rule: `method/PRODUCT_LANGUAGE.md`. The core, so a host snapshot of this page is not blind to it:
- UI-touching work names `Hedef kullanıcı: <profil> · Bu ekranda yapacağı iş: <görev>` (intake card, slice, review
  brief), from the host's end-user profiles (`slice-method.json` → `user_profiles`, template
  `templates/slice/user-profiles.md`). Profiles are assumptions corrected from real use, and are not permission roles.
- Development, audit and evidence notes never go on a product screen; information the user needs to know or act on
  now is shown, briefly and plainly. User-facing text and agent working notes live in separate fields; raw agent notes
  are never rendered. Every new warning is checked for necessity and for merging with existing text.
- Content assertions verify required data and behaviour, not process or disclaimer sentences; adding screen text so a
  test can find it is a defect (`method/TEST_PIPELINE.md`). Review checklist section F asks whether the target user can
  do their job on the screen. A user-goal tour (`templates/slice/user-goal-tour.md`) is a pre-check by a clean-context
  agent, not real user testing.

## Flow

```
coordinator              developer (separate session)    coordinator / reviewer        reviewer (separate session)
backlog -> slice file -> own worktree + port + DB    ->  simplify pass (2b)        ->  independent review
                                                     ->  clean-tree re-run
(numbered acceptance,    red test first, stays in the    (git status empty; the        (TAM: other model family,
 allowed files + usage   allowed list, writes the dev    dev report is not evidence)   mutations, real browser
 scan, review class)     report, never declares PASS                                   1280/390, checklist A–E)
                                                         slice tour (3b, when the     -> tour report + dispositions
                                                         behaviour rule applies)          before the verdict
                                         ┌──────────── REVISE <─────────────────────────────┤
                                         v                                                  v PASS
                 fix inside the same allowed list -> targeted re-review (SAME reviewer session, r2) -> closing note
                 (r2 brief: review-r2.py, narrow by default)
                                                                                         -> merge --no-ff on the owner's
                                                                                            word or written branch policy
                                                                                         -> post-merge: gate + critical set
```

1. **Slice** (`templates/slice/slice.md`, ≤150 lines): task, numbered testable acceptance items (K1…), out of scope,
   allowed-file list built from a `git grep` usage scan, standards compliance table, size and depth, review class. If a
   product question is open, no slice is written; the owner is asked.
2. **Developer** works in an own worktree with an own port and test DB. Behaviour changes start with a red test in a
   separate test-only commit. The developer never leaves the allowed list: they stop, and the coordinator extends the
   list in the slice's dated "Ekler" section. Report: `templates/slice/dev-report.md` (with the pre-review self-check).
   The developer never declares PASS.
2b. **Simplify pass** (coordinator, after the dev report, before the clean-tree re-run; added 2026-10-27 from
   CursorPanel practice). A fresh-context pass over the branch diff with five read-only lenses — reuse (helpers the
   codebase already has, re-implemented), simplification (redundant state, copy-paste with variation, dead branches,
   duplicated tests), efficiency (repeated I/O, N+1, lock scope, work on hot paths), altitude (a symptom patched on
   shared infrastructure instead of the mechanism), cut (additions the accepted requirements do not need:
   unrequested behaviour, options or configuration, speculative extension points, redundant abstraction, demonstrably
   unused code; each reported as `file:line · what · which acceptance item it lacks · usage evidence · confidence`) —
   then ONE behaviour-preserving commit applying the accepted findings, only when at least one finding is accepted
   (never a manufactured cleanup commit), and a written list of the skipped ones. A cut is accepted only when the
   slice owner confirms it is unrequested; uncertain or behaviour-changing removals go to the skip list. Skipped by rule: anything that changes a promised acceptance
   item, weakens a security rule or lies outside the diff (worth keeping → backlog ID). It is quality, not a bug hunt,
   and never replaces the review; a finding that turns out to be a defect goes back to the developer as a fix round
   before the review starts. The allowed list is unchanged; the pass re-runs the touched suites and refreshes any
   contract hashes it invalidates. Budget: about 15 minutes for all five lenses; report unfinished coverage instead
   of stretching it. When: always on FULL (TAM) slices; on LIGHT (HAFİF) slices above about 150 changed lines or when
   the diff touches a shared helper, repeated I/O or a new abstraction (line count is a cost heuristic, not a risk
   class). The skip list and the 2b commit SHA are inputs of the independent review (`templates/slice/review-brief.md`),
   because the reviewer sees a diff the pass changed. Measured basis: CursorPanel 2026-10-26/27, three passes on three slices (core
   #150, #155, #157): two real duplicate pre-boot readers the slice had missed, one data-loss defect (CSV export
   paged by id while sorted by date), about 10–15 minutes per pass.
3. **Clean-tree re-run**: a separate worktree of the candidate commit, `git status --short` empty, every command from
   the dev report → expected → actual, run by the coordinator or reviewer independently of the developer. Record it
   once; later references follow "Evidence validity and reuse" below. `scripts/slice/gate.sh` treats tracked changes
   AND untracked files that
   `.gitignore` does not cover as dirty (only its own log dir is exempt). Pass `--base <merge target> --stage dev`. It never reports PASS when no command ran or
   when a command's output says zero tests ran (unless that command has `"allow_empty": true`), and a control field
   given as a string (`"false"`) is a usage error (exit 2).
3b. **Slice tour** (owner decision 2026-11-05, after a Codex consult: adopt with changes). A goal-led browser tour of
   the candidate by an agent that is neither the developer nor the code reviewer (`templates/slice/user-goal-tour.md`,
   `Mode: slice`), run beside the review; its report is a review input. **Trigger: changed user behaviour and risk,
   not file names.** Required when a TAM slice changes a reachable user workflow, or any slice changes navigation, task
   completion, validation/recovery, permissions as presented to users, persistence feedback or responsive
   interaction, or copy that materially affects the user's decision. A mechanical UI change keeps its scripted browser
   evidence (6a) and a reviewer-confirmed exemption; an unavailable environment is never "not applicable", it is
   incomplete coverage. `route.py check` prints `ui_candidate: yes | unknown` with the matched paths as a hint; the
   reviewer confirms the user-visible impact (a backend change can alter a visible workflow).
   **Shape:** one affected persona, one goal from the real entry point, one relevant off-happy-path attempt, 1280 and
   390 for web; target 5–10 minutes, stop at 15 and report the coverage as incomplete. TAM adds only the personas and
   adverse cases the change implicates, not the phase-close matrix. A slice that is part of an unfinished outcome
   tours the reachable changed segment and lists the rest under "Not reached"; the whole outcome still gets its own
   outcome tour.
   **Findings** carry `confirmed | needs_validation | rejected` (a duplicate is `rejected`); `FINDINGS: n` is a count,
   not a verdict. **Blocking:** a confirmed security, privacy or permission violation, data loss or corruption, a wrong
   money effect; a reproducible failure of a numbered acceptance item or the agreed goal (including a control the user
   cannot reach or operate); missing, stale or incomplete required coverage. A credible critical risk still
   `needs_validation` blocks until validated; a stylistic preference is a backlog row. Tour and code-review findings
   go into the same review round; after a fix the repaired behaviour and its neighbouring paths are rechecked, open-ended
   exploration does not restart. `scripts/slice/tour.py check` runs before acceptance and at closeout. It reads only
   the current review round (its PASS verdict, report or exemption, dispositions; earlier rounds' dispositions only
   when carried forward explicitly) and compares the report's candidate with the checked HEAD: a later code change
   needs an impact note naming that HEAD or a rerun of the affected steps. It checks the
   record's structure and bindings, it cannot prove that the exploration was genuine.
   When a slice touches UI paths (or closes with a `## Kapanış notu`), `scripts/slice/registry.py` enforces two lightweight
   companion checks: `check-surface` confirms `docs/ai/pattern-registry.json` covers `"ui"` (or carries a reviewer-confirmed
   `Registry risk acceptance:` in a `PASS` review) and scans **added** UI lines against `doNotCopy[].matchRegex`;
   `check-graduation` verifies the closing note's `Kalıp mezunu:` line references real pattern/doNotCopy IDs, safe existing
   check/rule paths, or `yok — <reason>`. Hosts that replace `gate.sh` with a custom gate (e.g. `slice-gate.sh`) must wire
   a verbatim copy of `registry.py` just like `tour.py`, otherwise updates in ACEF will not reach the host gate.
   For changed test files, `scripts/slice/test-authenticity.py` provides a narrow diff-scoped fake-green scan
   (`add-warning`, `self-assert`, `silent-catch`, `status-only-smoke`). It warns and does not block;
   `--strict` blocks. On 15 January 2027 the owner reads the measurement (real and false warnings per rule) and decides for
   each rule: block, keep warning or drop. Until that decision it stays warn-only.
3c. **Stage tour by Codex** (owner decision 2026-11-08). The slice tour (3b) covers one change; the stage tour covers
   the running product. Codex (the `browser tours / exploratory UI` row in `method/MODEL_CHOICE.md`) walks the
   deployed or locally served integration branch like a person: real entry point, the main personas, the goals the
   stage delivered, one off-happy-path attempt per goal, 1280 and 390 for web; a mobile host walks the same goals on
   the simulator. **When:** at every stage boundary, before each promotion of the integration branch to main or to a
   release, and at least once a week while a stage is open. **Applies to every host**, not only the ones that already
   do it (Unusual Teamwork's `human-browser-<n>` runs before each release; the CRM's `Tur <n>` by the owner's rule of
   2026-11-05). The tour report follows `templates/slice/user-goal-tour.md` (`Mode: outcome`) and its findings are
   dispositioned like 3b findings; a blocking finding stops the promotion, not the stage's other slices. When Codex
   cannot run the walk (a sandbox or classifier refusal, as CursorPanel recorded), the coordinator runs it with a
   clean-context agent of another model family and records why. Scripted browser suites (6a) do not replace it:
   they prove what was scripted, the stage tour looks for what nobody scripted.
   **Case list and verdicts** (owner decision 2026-12-23: a tour that stays incomplete stops the promotion). The cases
   the tour walks stand in a file of the host, written before the tour and apart from its report: a table row per case,
   its id in the first column `ID` (`slice-method.json` → `stage_tour_cases`), and no other table. A case no browser can
   walk is not listed. Every listed case ends in the report with a verdict from a real browser: `PASS` or `FAIL P1`–`P4`,
   which stand alone in their cell. Everything else is open work and counts only with a backlog id in the same cell:
   `CASE-WRONG — <decision> · backlog <id>` (the product is right by a recorded decision, somebody must still change the
   case text), `EXTERNAL — <what is left, for whom> · backlog <id>` (a step only an outside party's real page can
   finish, somebody must still do it), or `backlog <id>`. "No fixture", "shared data", "the switch is off" and "not
   enough time" are no reason to stop: the tester builds the fixture, turns the switch and goes on.
   **One throwaway database per tester:** every tester of a stage tour gets an own database, made for this tour and
   dropped by its exact name afterwards, and is expected to create, change and delete data in it. Two testers never share
   one, and no tester is told to leave data unchanged because others use it.
   **The promotion stops:** `scripts/slice/tour.py stage <report.md>` runs before the integration branch is merged into
   `main` and before a release (step 7). Any exit code but 0 stops it: a listed case without a verdict and backlog id, a
   report or case list that is missing or cannot be read in full, or a tour older than 7 days. The days count from the
   report's `Tour date:` line, the day of its oldest verdict; a report that takes over rows of an earlier tour carries
   that tour's date. The check is not part of a slice gate. A slice merged straight into `main` on the owner's word is
   not a promotion; in a host without an integration branch the release is. A host that has not configured a case list
   keeps its normal gates and is stopped here. A `FAIL` is a verdict: the coordinator still rules on open findings as
   above.
   **What the check does not see:** whether the date is true, whether the host's case list is complete, whether a browser
   was really used, whether the backlog id exists, and whether each tester had an own database. Nothing stops until the
   host lists its cases and calls the command in its promotion step.

4. **Independent review** in a separate session (`templates/slice/review-brief.md` +
   `templates/slice/review-checklist.md`). Verify the claims, not the report. Re-apply every developer mutation and add
   at least one own mutation when mutations apply (see "Review classes"). When a package view/lang/config key changes, scan the hosts for includes
   (checklist B1). Before the verdict the reviewer confirms the tour's applicability (or its exemption), the report's
   binding to the candidate, the coverage reached and the disposition of every tour finding (3b).
   Verdict: PASS | REVISE — every verdict line outside fenced code reads exactly one of them, and they agree;
   `scripts/slice/codex-review.sh` reads anything else ("NOT PASS", the unfilled "PASS | REVISE", disagreeing lines)
   as a tool error, never a pass.
5. **REVISE** → fix inside the same allowed list (a fix that rests on an unverified code or provider claim tests that
   claim first, as the slice file says) → **targeted re-review in the same reviewer session**
   (`templates/slice/review-r2.md`): only the previous findings plus the fix diff. The reviewer who raised the findings
   checks them with its context intact; it is still never the developer's session. Only when that session is gone
   (context limit, crash) does a new reviewer session read the previous report plus the fix diff, and the r2 header
   says so (`Reviewer session: fresh — session gone: <why>`).
   **The r2 brief is generated, not hand-written** (owner decision 2026-11-03): `scripts/slice/review-r2.py brief` fills
   the template from the r1 report(s), the fix diff and the slice file. It contains each finding with its fix hunk,
   the places where two fixes meet (a test asked at each), the affected tests (`routing.test_map`; an unmapped code
   file adds the wider `test_map_fallback`), mutations on the fixed lines, the slice's race tests, and the contract set
   when its areas are touched. Scope is **narrow** by default. **Full** scope (the whole slice again) needs
   `--scope full --reason <reason>`, one of `personal-data`, `tenant`, `permissions`, `money`, `schema`,
   `fix-larger-than-slice`, `redesign`. A fix that hits a risk path rule, or is large relative to the slice
   (`review.r2_full_ratio`, default 0.5), is refused as narrow (SCOPE_UP). Every round-2+ report carries
   `Review scope: narrow | full — <reason>`. `review-r2.py check` fails a report without it, `full` without a listed
   reason, or a fresh session without the note; it warns on a full-suite run inside a review round. Neither scope owes
   a full suite; one by choice needs a written reason (Test budget).
   **Round caps** (owner decisions 2026-10-25, 2026-11-08 and 2026-12-21, R-6): after a second REVISE the coordinator stops
   patching and re-rules — redesign, split or narrow; "keep patching" is not a ruling, and a reviewer's suggested fix is
   a hypothesis, not a specification. `review-r2.py brief` refuses a round-3 brief unless it records that re-ruling
   (`--re-ruling`) and tags the blocking finding money-loss, data-loss or permission-break (`--blocking`); everything
   else becomes a backlog row. Round 4 and later need the same two lines, ruled fresh for that round, and do not wait
   for the owner: the coordinator rules and reports to the owner afterwards. `review-r2.py check` fails a round-3+
   report without these lines. Code that stays switched off until the owner enables it (dormant) is
   held to the HAFİF bar; its findings go to the backlog. An unmet committed acceptance item never becomes PASS silently, in any round: it is fixed, or
   the owner explicitly agrees the scope change (split, narrow) and the slice records it.
6. **Closing note** (`templates/slice/closing-note.md`): verdict, commits, durations, REVISE rounds, escaped defect,
   explicit tag-candidate judgement, tour (report or reviewer-confirmed exemption), deferred backlog IDs, cleanup. `scripts/slice/metrics.py` reads these fields.
7. **Merge** with `git merge --no-ff`: into `main` only on the owner's word; into owner-approved work branches after
   PASS and a green post-merge run. Post-merge: `gate.sh --base <merge>^1 --stage dev`, `{{standards_check}}`, affected tests, the project's
   critical set (`slice-method.json` → `critical_postmerge`). The full suite runs only for shared-infrastructure
   changes and at phase/group close. Before the integration branch goes to `main`, and before a release,
   `scripts/slice/tour.py stage <report.md>` must exit 0 (3c).
8. **Phase/group close**: exploration tour (`templates/slice/exploration-tour.md`) by another model family, as a user,
   personas × 1280/390 (a group that touches no UI records a reasoned browser N/A). A group with an open blocking finding is not closed.
   Slice tours (3b) supply prior evidence and known findings to this tour; they do not replace it.

## Evidence validity and reuse

These are method and template rules (`documented-only`); no script validates the bindings or grants reuse. The one
exception is the tour reports: `scripts/slice/tour.py check` validates a slice tour's bindings (3b), `tour.py stage` a
stage tour's verdicts and age (3c).

- **One record per execution.** Keep the command, expected/actual result, exit status, test count when applicable,
  and raw-log link in one canonical entry in the existing report or evidence directory. Identify its executor/role,
  candidate SHA, main base SHA and merge-base, test/standards versions (including configuration/baseline), and the
  relevant dependency/lockfile, DB schema/fixture, toolchain and environment bindings. Shared bindings may appear once
  in a report header; an entry names any exception. Record reproducible non-secret versions/configuration, not secrets.
  Missing bindings mean reuse is not justified. Developer entries remain claims until independently reproduced.
- **Keep the first independent clean run.** Every claimed developer command is reproduced in a separate clean
  worktree by the coordinator or reviewer. A developer PASS or log never replaces it. The reviewer checks the
  independent record's provenance, bindings and coverage, makes their own acceptance judgement, and executes all
  required targeted checks (including applicable red-first, mutations and browser checks). Referencing that record
  does not replace independent review or reduce the required reviewers or model-family separation.
- **Reuse only evidence that remains valid.** For an unchanged report or a later handoff, reference the successful
  independent broad-suite entry instead of producing the same run and log again. The person reusing it records the
  current candidate/base/environment, the original entry and why its covered behaviour is unaffected. Same SHA alone
  and equal `range-diff` alone are insufficient; all relevant bindings and coverage must still hold.
- **Invalidate by impact.** A code, base, test/standards, dependency, DB/fixture, toolchain or relevant environment
  change invalidates affected evidence. Rebase/conflict resolution and changes on main require the same impact
  check. Re-run affected checks; if the impact cannot be bounded reliably, run the broader affected suite. Keep the
  old record under its original bindings; never relabel it as a new execution. Required targeted REVISE checks,
  explicit stronger high-risk/TAM or project repeat obligations, and merge/post-merge/phase-close gates still run.
- **No false PASS.** NOT_RUN, zero tests, or failed/incomplete commands are not passing test evidence. A gate's
  explicit `allow_empty` exception for a non-test check does not prove test coverage. Missing required evidence blocks
  PASS; neither a link nor a previous verdict repairs it.
- **One verdict per required reviewer and round.** Its existing `review.md` / `review-r<n>.md` is canonical; each
  reviewer retains their own decision. Slice summaries, checklist/K rows and the closing note link to the canonical
  evidence and current verdict rather than copying logs or rewriting findings. Keep report names, verdict syntax,
  fixed closing/metrics fields and cost fields; a short compatibility summary is a reference, not another review.

## Roles

| Role | Does | Never |
|---|---|---|
| Owner | product decisions, the word for merging to `main`, pushing, going live | — |
| Coordinator | writes slices, opens lanes, extends allowed lists with a date, clean-tree re-run, closing note, merge within policy, backlog/status document, standards baseline | reviews code it wrote; commits to `main` without the owner |
| Developer | red test → code, dev report | edits outside the allowed list, declares PASS, merges |
| Reviewer | clean tree, acceptance items, mutations, browser, checklist, verdict | fixes product code, merges |

Developer and reviewer are never the same session. Without subagents, run the steps in order but use a separate
session or `scripts/slice/codex-review.sh` for the review.

## Review classes (by domain, not by line count)

| Class | When | What |
|---|---|---|
| **TAM** (full) | money, permissions/tenant, state transitions, migrations, security; hot/shared files | separate session; another model family (Codex) **mandatory for money and migration slices**, recommended for other TAM; a second reviewer for browser and mutations; **3–5 mutations per new or changed rule**; real browser 1280/390 including error paths when the slice touches UI; checklist A–E; TAM annex (finding discipline, Cloudflare MIT derivative) |
| **HAFİF** (light) | test-only, docs, tooling, catalogue screens, translations | one independent review; **one mutation per behaviour change**; browser evidence when the slice touches UI (reasoned N/A otherwise, below); checklist A (+ B/C when relevant); similar small slices may be combined |

Applicability (both classes):

- **Browser / real-UI check** only when the slice touches UI: a route, a view/template, or a UI component. Otherwise it
  is `not applicable: no route/view/component touched`.
- **Slice tour** when the changed-behaviour rule of step 3b applies, whatever files changed. Otherwise
  `Tour: not applicable: <reason>`, confirmed by the reviewer; an unavailable environment is never a reason.
- **Mutations:** 3–5 per new or changed rule only for TAM. HAFİF: one mutation per behaviour change; no new or changed
  behaviour means `not applicable: <reason>`.
- **Re-review** after REVISE runs in the same reviewer session (step 5), not a new one.

Record each applicability decision in the slice and dev report; the independent reviewer confirms it in the review. A
skipped applicable check is never N/A. These exceptions do not relax TAM requirements, including the mandatory
different model family for money and migration slices.

Always required, in both classes — the core this lane keeps from ACEF:

1. numbered, individually testable acceptance items;
2. a scanned allowed-file list (dated additions only);
3. a clean-tree re-run of every claimed command before review;
4. an independent reviewer in a separate session (never the developer's);
5. mutations — TAM 3–5 per new or changed rule, HAFİF one per behaviour change — each with an evidence file, re-applied
   by the reviewer plus one of their own; otherwise the applicability reason above;
6. 6a: real-browser (scripted) evidence of the new scenario from its real entry point when the slice touches UI;
   6b: an independent, goal-led slice tour report before PASS when the step 3b rule applies; otherwise the
   applicability reasons above;
7. a targeted re-review in the same reviewer session after REVISE, from the generated brief
   (`scripts/slice/review-r2.py`), narrow unless a listed reason makes it full;
8. a closing note with the fixed fields.

## Parallel lanes

- At most **5 development lanes** and **2 heavy test/browser slots** (single-slot tools such as browser E2E suites: 1). Lane
  count = number of slices that are independent right now; dependent slices run in sequence.
- Every lane: own worktree, own port (`lanes.port_from–port_to`), **own test DB** (`lanes.db_pattern`, the name contains
  `testing`), own `TMPDIR`. The owner's preview port and DB belong to the owner only.
- One writer per hot file per wave (`templates/slice/locks.md`); other lanes extend through traits/partials/events;
  rebase before review; one merge queue.
- Shared record files are per slice (report, standards note `baseline-notes/<ID>.md`, questions); only the merger
  writes the shared standards baseline and the CHANGELOG.
- An agent past 90 minutes is checked; without progress it is restarted with a narrowed task and logged in
  `interventions.json` (`schemas/slice-interventions.schema.json`).

## Cost accounting

The lane's cost is measured per slice, not estimated. The dev report's "Maliyet" section
(`templates/slice/dev-report.md`) carries:

| Field | Who fills it | What |
|---|---|---|
| `Duvar-saati-geliştirme-dk` | developer | wall-clock minutes from the developer's start to the dev report |
| `Duvar-saati-dilim-dk` | coordinator, at close | wall-clock minutes from the slice file to the closing note (all rounds) |
| `Token-geliştirici`, `Token-inceleme`, `Token-koordinatör` | each role, own session | `<in>/<out>` totals as the client or API reports them (re-review included in `Token-inceleme`) |
| `Token-toplam` | coordinator, at close | sum of the three |
| `Ölçüm-kaynağı` | whoever fills a number | where it came from (client usage command, API usage, log) |

A value that was not measured is written `ölçülmedi`, never guessed. The closing note's `Süre-geliştirme-dk` and
`Süre-inceleme-dk` stay what `scripts/slice/metrics.py` reads; the cost fields let a phase compare the lane's real cost
(wall time and tokens per slice) with the v2 lanes'.

## Never

- Commit or merge to `main` without the owner's word; push without the owner's word; force-push.
- Use a shared DB, the owner's preview port/DB, or another lane's DB.
- `git stash` inside a worktree; `git add -A` (add by name).
- Make tests green by loosening a test, timeout, or assertion; report a failed or skipped step as passed.
- Declare your own code PASS; treat the dev report as evidence.
- Put production data into the repo, evidence, chat, or an external service.
- Leave an exception unwritten (a standards deviation missing from the slice's compliance table = REVISE).

## Stack profiles

The core never names a language, framework, or tool. Every stack-specific command in the templates, the example
`slice-method.json`, and the gate is a placeholder:

| Placeholder | Meaning |
|---|---|
| `{{test_command}}` | the project's automated tests (with a selector for the slice's tests) |
| `{{static_analysis}}` | type checker / linter whose findings gate a merge |
| `{{boundary_check}}` | module/package dependency ratchet (`true` when the stack has none, said so in the profile) |
| `{{standards_check}}` | standards ratchet: the core engine `scripts/slice/standards-check.sh` with the stack's rules |
| `{{project}}` | the application's name in examples (DB patterns, package prefixes) |

A stack profile (`stacks/<stack>/profile.json`, schema `schemas/stack-profile.schema.json`) fills the four command
placeholders plus optional keys used by the review checklist (`route_list`, `app_shell`, `migrate_roundtrip`,
`browser_smoke`, …). An application points at its copy with `slice-method.json` → `"stack_profile"`;
`scripts/slice/gate.sh` expands `{{key}}` in `gate.commands[].run` from it (or from `--profile` /
`SLICE_STACK_PROFILE`) and resolves every command before running any: an undefined or empty key, a key that is not
lower snake_case, or a `{{…}}` left after expansion exits 2. `scripts/slice/standards-check.sh` adds the profile's
`standards.tool_error_patterns` to its tool-error wording (an invalid rule or profile pattern is exit 2); `gate.sh` adds
`gate.zero_tests_patterns` to its zero-tests check; `scripts/slice/metrics.py --profile` reads the profile's
`metrics` object; `scripts/slice/selfcheck.sh` runs an adapter only when its `selfcheck.requires` toolchain is present
(or `--stack <name>`). Adding a stack: `docs/slice-lane/adoption.md` ("Adopt in a new stack").

## Files in acef

```text
method/SLICE_LANE.md                 this page
templates/slice/                     slice, dev-report, review-brief (+ TAM annex), review-checklist (A–E), review-r2,
                                     closing-note, invariants-skeleton, locks, module-CLAUDE, exploration-tour,
                                     user-goal-tour, user-profiles (host end-user profiles)
scripts/slice/gate.sh                runs slice-method.json gate.commands, {{placeholders}} from the stack profile;
                                     one summary line; exit 0/1/2/3; --base/--stage: test scope from the diff
                                     (route.py), one line per run in <git common dir>/acef/gate-runs.jsonl
scripts/slice/standards-check.sh     standards ratchet engine; rules from the stack adapter
scripts/slice/codex-review.sh        read-only review call with a required model (other model family)
scripts/slice/metrics.py             measurement table from slice/review files and git history (--profile)
scripts/slice/route.py               route from intake facts ("card") and the diff check against the declared route
                                     ("check": ROUTE_UP stops, OVER_CEREMONY warns); path rules: stack profile "routing";
                                     changed files -> affected tests ("routing.test_map", wider fallback when unmapped);
                                     "scope": docs | affected | full for gate.sh, no declared route needed
scripts/slice/review-r2.py           r2 brief from the r1 report, fix diff and slice ("brief": narrow by default, full
                                     only with a listed reason, SCOPE_UP stops); "check": scope/session lines of a
                                     round-2+ report (FAIL), full-suite run in a review round (WARN)
scripts/slice/tour.py                slice tour record check ("check"): applicability or confirmed exemption, report
                                     present and bound to the candidate, persona/viewports/coverage, a disposition per
                                     finding, no open blocker, the review names the report; structure, not exploration.
                                     "stage", before a promotion or release (3c): every listed case has a verdict or a
                                     backlog id, the tour is at most 7 days old; prints the counts
scripts/slice/registry.py            pattern-registry & graduation checks ("check-surface": UI coverage / confirmed
                                     risk acceptance + doNotCopy added-line regex; "check-graduation": closing-note
                                     Kalıp mezunu line verified against registry IDs or safe relative files)
scripts/slice/ui-copy-hints.py       review hint: new visible strings with a profile's "may confuse" terms, long
                                     explanatory lines; warns only, exit 0
scripts/slice/selfcheck.sh           the lane's own gate: syntax, templates, core + adapter self-tests, metrics
                                     fixture, and a scan that the core names no stack or source project
scripts/slice/tests/                 gate (incl. placeholders, zero tests), gate-scope (test scope), codex-review, standards-check (incl. regex errors),
                                     schema types, review-r2 (brief, SCOPE_UP, check), tour (check), stage-tour (stage),
                                     selfcheck self-tests + metrics fixture
schemas/slice-method.schema.json     project declaration (slice-method.json, incl. "stack_profile")
schemas/stack-profile.schema.json    stack profile (the four required placeholders)
schemas/slice-interventions.schema.json  intervention log
docs/slice-lane/                     README (Turkish source), adoption (incl. "Adopt in a new stack"), TEST-RUN (owner
                                     walkthrough for a first real run), open-questions,
                                     SOURCES (the only place source projects are named), examples/
stacks/<stack>/                      adapter: profile.json, gate.sh wrapper, boundary checker, standards rules,
                                     checklist commands, examples, tests (list: the adapter's README)
archive/slice-lane/                  METHOD-01 reviews, metrics demo 2026-10-19, slice-method CHANGELOG (provenance)
LICENSES/security-audit-MIT.txt      Cloudflare MIT text for the TAM annex derivative
```

The scripts are written to be copied into an application's `scripts/`; their defaults assume that app layout, and the
self-tests pass explicit paths. The scripts are not installed by `scripts/install-acef-tools`.

## Adoption in an application

Since 2026-10-25 the kit installs with one command and updates safely. The record keeps the selection; an update
replaces only ACEF files the host has not edited (edited ones are kept and reported) and never overwrites host
configuration:

```sh
node $ACEF/scripts/install-acef-skills --repo <app> --profile slice            # one tool (default codex) + 4 skills
node $ACEF/scripts/install-acef-slice-kit --repo <app> --stack <stack>          # templates, method snapshot, scripts
ACEF_SOURCE=$ACEF node $ACEF/scripts/update-acef-installation --repo <app>    # later: same selection, no BMAD guard
```

`--skills-dir <dir>` (with one `--tool`) installs skills where the host's agent reads them (for example
`.agents/skills`). `docs/ai/ACEF_INSTALLATION.json` holds no machine paths or install times; those live in the
self-ignored `.acef/local/`. The manual steps below remain the reference for what the installer does:

```sh
ACEF=/path/to/acef; STACK=$ACEF/stacks/<stack>
cp -R $ACEF/templates/slice <app>/docs/slices/_templates
cp $ACEF/docs/slice-lane/examples/slice-method.example.json <app>/slice-method.json   # {{project}}, paths, commands
cp $STACK/profile.json <app>/scripts/stack-profile.json                              # "stack_profile" points here
cp $ACEF/scripts/slice/{gate.sh,standards-check.sh,codex-review.sh,metrics.py,route.py,review-r2.py,tour.py} <app>/scripts/
cp $STACK/standards/rules.example.json <app>/scripts/standards/rules.json            # + the adapter's other files
<app>/scripts/standards-check.sh --print-baseline <app> > <app>/scripts/standards/baseline.txt   # merger, clean main
<app>/scripts/gate.sh <own worktree path>
python3 -I <app>/scripts/metrics.py <app>/docs/slices --backlog <app>/docs/backlog.md --profile <app>/scripts/stack-profile.json
```

Adoption status of the source projects at import: `docs/slice-lane/SOURCES.md` ("Adoption status at import"). The
lane's own gate: `bash scripts/slice/selfcheck.sh`.

## Enforcement honesty

In `method/RULE_ENFORCEMENT_MAP.md` terms: the gate, standards ratchet, and module-boundary ratchet are **machinery**
inside the application; the independent reviewer is a **shard** (a fresh session with a brief) and the targeted re-review
continues that shard; the r2 brief and its scope check are **machinery** the coordinator runs (`review-r2.py`; a host
can add `review-r2.py check` to its gate commands); so is the slice tour record check (`tour.py check`, before
acceptance and at closeout; it checks structure, not genuine exploration) and the stage tour check (`tour.py stage`,
before a promotion or release; a host makes it a hard stop by calling it in its own promotion step); the gate's test
scope is machinery only where the host sets `gate.require_scope` and marks its commands, and its `--base` stays the
caller's word (printed and logged); the allowed-file list, the "never" list, and the closing note are
**documentation-only** until the planned closing-note gate exists. No ACEF hook or validator enforces this lane.

## Planned (v0.2) and open (v0.1.2)

Planned from the measurement demo (`docs/slice-lane/open-questions.md`, `archive/slice-lane/metrics-2026-10-19.md`):

1. **Closing-note gate** — `scripts/slice/closing-check.sh <slice>` before merge: closing-note fields filled without
   placeholders and `Durum: KAPANDI`, otherwise no merge (REB: only 3 of 25 closing headings were filled).
2. **REVISE reason enum** — a fixed `reason` column in review findings: `ürün-hatası | test-boşluğu | spec-metni |
   izinli-liste | ortam | standart`; `metrics.py` prints the distribution (175 REVISE reports in REB are
   unreadable by reason today).
3. **Time/token header** — line 3 of every review report: `Süre: <min> · Token: <in>/<out> | ölçülmedi`; `metrics.py`
   reads it instead of the git-timestamp proxy.

Open low-severity items from `archive/slice-lane/METHOD-01-review-r2.md` (non-blocking, v0.1.2):

- **R1** — `docs/slice-lane/SOURCES.md` LL row: give the last commit per file (docs/standards `7cf9936`,
  gate `9f953e4`, standards-check `7bf90faa`, baseline `fad01981`).
- **R2** — `docs/slice-lane/open-questions.md` #8 and `SOURCES.md` ("Adoption status at import"): cite `COORDINATOR-STATE-2026-10-19.md:29` and
  `OVERNIGHT-2026-10-17.md:81` for the LL push claim.
- **R3** — `scripts/slice/standards-check.sh`: apply the "No such file or directory" heuristic only when `count_regex`
  matched nothing; add review case E to the self-test.
- **R4** — `LICENSES/security-audit-MIT.txt` carries a provenance header, so SOURCES' "(aynen)" is inaccurate: move the
  header to a NOTICE/README or reword to "(licence text verbatim, provenance header on top)".
- **FIX03-R5** (pre-existing, from the PR #4 review) — `scripts/slice/standards-check.sh` reads the rule TSV with
  `IFS=$TAB`; tab is IFS whitespace, so an empty field (empty `label`, empty `run`) shifts the fields after it, and a
  missing `label` moves `requires` into LABEL, which skips the prerequisite check. Fix: a non-whitespace separator or
  per-field defaults in the parser, plus a self-test.

## Reconciled v2 statements

Owner decision 2026-10-20 (relayed by the coordinator: "admission yanında ayrı hat"): the Slice lane is a lane
**beside admission**. It is the default for attended, single-team, owner-present work and does not go through ACEF
admission, typed approvals, `acef-next` model binding, or the Fix counters. The v2 admitted lanes (Fix / Standard /
Full, Baseline or Guarded) remain for unattended, multi-worker, or unsupervised delivery. The v2 text is kept; a
"Slice lane exception" sentence next to each statement applies the decision. Line numbers are on `main` at tag
`v3.0.0-alpha`.

Interpretation (owner may override): the decision defines the lane by attendance, not size, and does not retire the
native short-circuit. Truly tiny reversible one-boundary/one-surface work therefore stays native; the Slice lane starts
where native ends, for attended work that would otherwise be admitted. Rows marked ¹ rest on this reading.

| v2 statement (file:line) | v2 statement | Was in conflict with the Slice lane | Reconciled: exception at |
|---|---|---|---|
| `AGENTS.md:9` ¹ | reversible one-boundary/one-surface work uses the native workflow, no ACEF artifacts | the lane did not say whether tiny work still goes native or becomes a HAFİF slice | `AGENTS.md:12` |
| `AGENTS.md:31` | start ACEF (admission) for persistence/migration, security/permissions, money, state machine, multi-session coordination … | the lane handles exactly these attended cases as TAM slices without admission | `AGENTS.md:34` |
| `AGENTS.md:44`, `method/DELIVERY_RULES.md:64`, `method/OPERATING_MODEL.md:358` | every admitted actor binds the model/effort printed by `acef-next` (provider-neutral routing policy) | the lane picks the reviewer model via `REVIEW_MODEL` / `slice-method.json` and `codex-review.sh`; no `acef-next` | `AGENTS.md:47`, `method/DELIVERY_RULES.md:71`, `method/OPERATING_MODEL.md:365` |
| `AGENTS.md:57`, `method/DELIVERY_RULES.md:199` | review remediation capped at two cycles; two consecutive non-PASS → `REPLAN/SPLIT` | the lane has no circuit breaker; REVISE → r2 → r3 … without a cap | `AGENTS.md:58`, `method/DELIVERY_RULES.md:203` |
| `method/DELIVERY_RULES.md:14` ¹, `:56` | native is the default for contained work; ACEF Standard handles scoped work with independent review | for attended work the lane, not Standard, is the default for scoped work with independent review | `method/DELIVERY_RULES.md:17`, `:60` |
| `method/DELIVERY_RULES.md:93` | preflight artifact before any admitted lane executes | the lane has no preflight artifact; the slice file plays that role | `method/DELIVERY_RULES.md:97` |
| `method/DELIVERY_RULES.md:111`, `:113` | small feature → ACEF Standard; large feature/epic → ACEF Full by default | attended features and epics run as slices grouped into phases with an exploration tour | `method/DELIVERY_RULES.md:116` |
| `method/GUARDED_LANE.md:15`, `:97` | at epic scope ACEF Full is the default; non-Full Guarded epics need typed human approval | attended risky epics run as TAM slices without typed approval records | `method/GUARDED_LANE.md:17`, `:101` |
| `method/OPERATING_MODEL.md:42` ¹, `:329` ¹ | admission: contained work native, everything needing controls admitted to ACEF | same question as `AGENTS.md:9/31` | `method/OPERATING_MODEL.md:45`, `:331` |
| `method/OPERATING_MODEL.md:375` | Fix: the same reviewer may do one delta recheck; one review cycle | the lane's re-review runs in the same reviewer session but may repeat (no cycle cap) | `method/OPERATING_MODEL.md:379` |
| `method/OPERATING_MODEL.md:378` | Fix: 30-minute hard stop, 4 commits, 5 files, 50 lines | the lane checks an agent at 90 minutes; size is bounded by the ≤150-line slice and the allowed list, not by counters | `method/OPERATING_MODEL.md:379` |
| `method/BMAD_V2_LANE.md:6` | small/ongoing work uses ACEF Standard | see `DELIVERY_RULES.md:56` | `method/BMAD_V2_LANE.md:8` |
| `README.md:169` ("Install & use", step 3) | `/acef` selects Fix, Standard, or Full for admitted work | the front door (`skills/acef/SKILL.md`) did not know the Slice lane | `README.md:172`; front door: `skills/acef/SKILL.md:34` (step 2) and `:45` ("Slice lane selection", read before the admission short-circuit) |

The H1 banners of `AGENTS.md`, `method/DELIVERY_RULES.md`, `method/OPERATING_MODEL.md`, `method/GUARDED_LANE.md`,
`method/BMAD_V2_LANE.md`, and `method/CONTROL_RATIONALE.md` point here. The condensed copies under
`skills/acef/references/` are not changed; `/acef` reads the Slice lane selection in `SKILL.md` before them.

Consistent, not conflicting: `method/CONTROL_RATIONALE.md:199` and `:205` (worker scope and evidence manifests earn
their cost when work is delegated, unattended, or later-audited; a skeptical re-run is the stronger backstop) — this is
the rationale for the lane split above. `method/GUARDED_LANE.md:21` (human push approval) matches the lane's "never push
without the owner".
