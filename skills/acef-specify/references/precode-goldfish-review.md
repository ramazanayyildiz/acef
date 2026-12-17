# Pre-code Fresh-Context Review (Goldfish Gate)

Before marking a Route B / `acef-specify` plan ready for implementation, run an independent fresh-context reviewer
("Goldfish") that did **not** participate in the planning conversation ("Elephant").

> **Scope:** Applies to `acef-specify` / Route B work (including non-Full lightweight exceptions). Small, reversible
> single-repo slices in the `Slice lane` do not run this gate.  
> **Full BMAD:** In Full BMAD the existing Architecture Conformance Gate is the Goldfish gate; do not add Review B or
> EGM on top of it. (If trialed on greenfield/Full BMAD work, run EGM only as the operating mechanism of that gate
> while preserving its existing mismatch-table, golden-neighbor, and coverage checks.)  
> **Calibration note:** Adopted from an `n=1` multi-repo trial (2026-12-17) where Review B and EGM Stage 9 proved
> complementary (`0` technical false alarms across verified findings). Re-evaluate defaults after the first two real
> features.

## 1. Selecting the Review Mode

| Work risk profile | Required pre-code review |
| --- | --- |
| **Standard / medium-risk Route B** (default) | **Review B** — 1 fresh-context reviewer. |
| **High-risk Route B** (payment/money, PII/personal data, security/auth boundaries, or major data-model/migration changes) | **Review B + unmodified EGM Stage 9 in parallel** — blind to each other against the identical frozen plan. |

### EGM Stage 9 Provenance & Missing-Runtime Rule
- **Upstream source & pinned revision:** `google/elephant-goldfish-model@8c29f56` (local runtime checkout, e.g.
  `egm-runtime`).
- **Preflight requirement:** Whenever EGM Stage 9 is required, record its resolved local path and verified commit SHA
  in `docs/ai/ACEF_PREFLIGHT.md` before starting the review using one exact line, e.g.:
  `- EGM runtime: google/elephant-goldfish-model@8c29f56 (<resolved local path, e.g. /path/to/egm-runtime or ./egm>)`.
- **Fail closed if absent:** If EGM is not installed or its path/commit does not resolve, record
  `EGM Stage 9: NOT RUN` (do **not** silently skip it). Run Review B as usual; the high-risk item may proceed to
  implementation **only** with a recorded, explicit human-owner risk acceptance.
- **Unmodified upstream flow:** Run `egm-review` Stage 9 with all three upstream reviewers unchanged
  (`egm-implementation-readiness`, `egm-codebase-details`, `egm-style`). Do not strip reviewers or edit upstream
  persona files. Report `egm-style` / editorial findings **separately** from technical blockers and majors.
- **No plan rewriting for EGM:** Do not alter the `acef-specify` plan's headings to satisfy EGM; point EGM's
  `DetailedRange` at the existing design/planning breakdown line range.

### Resolving the Gate (No `PENDING` Deadlock)
- **Stop EGM at the findings report:** Never auto-select or fabricate a final human-approval option inside EGM.
  EGM's own internal Stage 9 checkpoint stays `PENDING` inside EGM's report.
- **One readiness decision in ACEF:** An internal `PENDING` inside EGM's report does **not** deadlock `acef-specify`.
  Once both reports are written and any confirmed technical blockers are resolved (or escalated), the human owner
  records the readiness decision **once** in the ACEF `acef-specify` output (`Ready for implementation: yes` when no
  unresolved technical blockers remain, or with an explicit typed risk acceptance).

## 2. Input Isolation & Honesty

Give each Goldfish reviewer **only**:
- the frozen spec/plan (read-only),
- the original product request / requirements sources,
- the selected repository revision(s) (and `codebase-map.md` files if the planner used them).

**Never pass** the planning conversation history, the author's defense/commentary, prior review scores, or the other
parallel reviewer's output.

Record the **isolation class** actually enforced:
- `tool-confined` — file/search tools restricted to the read-only review directory (preferred), or
- `transcript-audited` — instruction-based isolation verified by scanning every recorded tool call.

**Preflight declaration:** Because a sandboxed conductor cannot inspect its own harness confinement, the launcher must
declare the enforced isolation class in `docs/ai/ACEF_PREFLIGHT.md` (e.g. `- Reviewer isolation: tool-confined`). Read
that declared value from `ACEF_PREFLIGHT.md` when filling `Isolation:`; if it is absent and you cannot audit reviewer
transcripts, record `unverified` (do **not** guess `tool-confined` or `transcript-audited`).

If no fresh-context subagent/process is available in the current harness, **stop and record `Pre-code review: NOT RUN`**.
An in-context self-review is **not** a Goldfish review.

## 3. Review B Contract (Tested Verbatim Method & Prompt)

Use the exact method text tested in the 2026-12-17 trial without unmeasured additions (changes such as adding an
explicit abuse-path clause must be evaluated in a separate comparison before replacing this text):

> Give an independent reader the original request, selected source snapshot and proposed handoff, without the planning
> conversation. Have them trace success, a failure and recovery, try to disprove the first test, and identify any
> contradictory or missing contract. Verify each finding against code and the plan. Distinguish observed defects,
> proposed-design gaps and unresolved choices. Separate blockers from follow-ups. Update the affected work and recheck
> it. If working alone, mark Review B pending. Never claim it occurred. A local task can use the existing independent
> review channel.

Reusable prompt template (tested shape, repo-agnostic):

```text
You are an independent reviewer. You did not take part in the planning.

Your working directory contains:
- the original request and product specification (read-only)
- the selected source snapshot of the affected repository/repositories (read-only)
- navigation maps, if the planner used them (read-only)
- the proposed requirements, design, and plan you are reviewing (read-only)
- the review method above

Do the review as the review method describes: trace success, a failure and recovery; try to disprove the first test;
find contradictory or missing contracts. Verify every finding against the code and the plan, citing file and line.
Distinguish observed defects, proposed-design gaps and unresolved choices. Separate blockers from follow-ups.

Read and search files in this working directory only. Do not write project files or run commands that modify state.

End your review with a verdict line: READY, REVISE, or BLOCKED. Never fabricate human approval.
```

## 4. Four-Step Cycle & Loop Cap

1. **Elephant drafts** and freezes the plan.
2. **Goldfish reviews** (Review B, plus EGM Stage 9 in parallel for high-risk work).
3. **Elephant updates** the plan to address confirmed blockers — or records a reasoned, code-backed objection.
4. **Goldfish re-checks blockers only, at most once (max 1 re-check round).**

Any blocker that remains unresolved after the single re-check round **escalates to the human owner** for an explicit
decision or typed risk acceptance. Do not start a second re-check loop. Unrelated safe preparatory work may continue.

## 5. Minimum Record in `acef-specify` Output

Default file: `docs/ai/ACEF_SPECIFY.md`. Validated mechanically by
`.acef/bin/acef-process-validator --check precode-review` (optional `--spec <path>` and `--high-risk` for standalone
plans) and enforced before implementation by `lane-selection`, `lane-closeout`, `precommit-gate`, and `acef-next`
(planning phases stay open until `Ready for implementation: yes` or an implementation phase starts).

**Format rules (for deterministic validation):**
- Keep every field on a **single line** starting with the **exact token** (no commentary, no `→` progression like
  `REVISE → READY`, no multi-line wrapping). Put explanations in a separate note section **above** `Pre-code review:`.
- For `Pre-code review` and `Review B verdict`, record the **final** verdict after any re-check.
- For `Report path(s)`, use a single comma-separated line (or an indented `- ` sub-list directly beneath it). When a
  re-check occurred (`Re-check rounds used: 1`), list the re-check report **after** the initial report (and end the
  re-check report with its own `Verdict: READY|REVISE|BLOCKED` line).
- For `Unresolved technical blockers`, write `none` or comma-separated IDs (e.g. `BLK-1, BLK-4`).
- For `EGM Stage 9`, keep the exact phrase `written (internal gate PENDING)` when EGM ran, and include
  `Stage 9 gate: PENDING` in the EGM report.

```md
Pre-code review: READY | REVISE | BLOCKED | PENDING | NOT RUN
- Run ID: <active runId when an active ACEF run exists>
- Story: <activeStory when an active ACEF run exists>
- Reviewed plan SHA-256: <16-64 hex chars from `.acef/bin/acef-process-validator --repo . --plan-hash --spec docs/ai/ACEF_SPECIFY.md`>
- Mode: review-b | review-b+egm-stage9-parallel
- Review B verdict: READY | REVISE | BLOCKED | NOT RUN
- EGM Stage 9: written (internal gate PENDING) | NOT RUN | n/a
- EGM runtime (when applicable): google/elephant-goldfish-model@8c29f56 (<local path recorded in ACEF_PREFLIGHT.md>)
- Isolation: tool-confined | transcript-audited
- Re-check rounds used: 0 | 1 (max 1)
- Report path(s): <path(s)>
- Unresolved technical blockers: none | <IDs escalated to owner>
- Style/editorial notes (separate, non-blocking): <count or n/a>
- Human readiness decision: approved (YYYY-MM-DD) | risk-accepted (<reason>) | pending
```
