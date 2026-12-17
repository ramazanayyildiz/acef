# Pre-code Fresh-Context Review (Goldfish Gate)

Before marking a Route B / `acef-specify` plan ready for implementation, run an independent fresh-context reviewer
("Goldfish") that did **not** participate in the planning conversation ("Elephant").

> **Scope:** Applies to `acef-specify` / Route B work (including non-Full lightweight exceptions). Small, reversible
> single-repo slices in the `Slice lane` do not run this gate.  
> **Calibration note:** Adopted from an `n=1` multi-repo trial (2026-12-17) where end-to-end adversarial review and
> microscopic code-detail review proved complementary (`0` technical false alarms across verified findings).
> Re-evaluate defaults after the first two real features.

## 1. Selecting the Review Mode

| Work risk profile | Required pre-code review |
| --- | --- |
| **Standard / medium-risk Route B** (default) | **Review B** — 1 fresh-context reviewer. |
| **High-risk Route B** (payment/money, PII/personal data, security/auth boundaries, or major data-model/migration changes) | **Review B + unmodified EGM Stage 9 in parallel** — blind to each other against the identical frozen plan. |

- Keep upstream Google EGM Stage 9 (`egm-review` Stage 9: `egm-implementation-readiness`, `egm-codebase-details`,
  `egm-style`) **unmodified**; do not strip reviewers or inject extra prompts into its persona files.
- Report `egm-style` / editorial findings **separately** from technical blockers and majors.
- Do not modify the `acef-specify` plan's headings to satisfy EGM; point EGM's `DetailedRange` at the existing
  design/planning breakdown line range.
- **Stop when the findings report is written.** Never auto-select or fabricate a final human-approval option; record
  the Stage 9 gate as `PENDING`.
- **Full BMAD / greenfield note:** Do not stack EGM on top of the existing independent architecture gate. If trialed
  on greenfield/Full BMAD work, run it as the operating mechanism of that gate while preserving its existing
  mismatch-table, golden-neighbor, and coverage checks.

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

If no fresh-context subagent/process is available in the current harness, **stop and record `Pre-code review: NOT RUN`**.
An in-context self-review is **not** a Goldfish review.

## 3. Review B Contract (Default, 1 Fresh-Context Agent)

Prompt the independent reviewer to (read-only, zero code edits):
1. Trace **1 normal (success) path**, **1 failure path**, and **1 recovery or abuse/security path** end-to-end across
   affected repositories against actual code.
2. Attempt to **disprove the plan's first gap-exposing test** (check whether it could pass for the wrong reason or miss
   concurrency/state races).
3. Flag **contradictory, stale, or missing cross-repo contracts**, wrong file paths/symbols/line numbers, missed
   writers/consumers of non-negotiable rules, and unstated assumptions presented as facts.
4. Verify every finding against code (`file:line` and symbol) and the plan (`plan:line`).
5. Distinguish **Blockers** (money, security, data integrity, broken contract, or build-blocking omission) from
   non-blocking **Follow-ups**, and distinguish observed defects, proposed-design gaps, and unresolved owner choices.
6. Return a verdict (`PASS` or `REVISE` / `BLOCKED`). Never fabricate human approval or start implementation.

## 4. Four-Step Cycle & Loop Cap

1. **Elephant drafts** and freezes the plan.
2. **Goldfish reviews** (Review B, plus EGM Stage 9 in parallel for high-risk work).
3. **Elephant updates** the plan to address confirmed blockers — or records a reasoned, code-backed objection.
4. **Goldfish re-checks blockers only, at most once (max 1 re-check round).**

Any blocker that remains unresolved after the single re-check round **escalates to the human owner** for an explicit
decision or typed risk acceptance. Do not start a second re-check loop. Unrelated safe preparatory work may continue.

## 5. Minimum Record in `acef-specify` Output

```md
Pre-code review: PASS | REVISE | PENDING | NOT RUN
- Mode: review-b | review-b+egm-stage9-parallel
- Isolation: tool-confined | transcript-audited
- Re-check rounds used: 0 | 1 (max 1)
- Report path(s): <path(s)>
- Unresolved blockers: none | <IDs escalated to owner>
- Style/editorial notes (separate, non-blocking): <count or n/a>
```
