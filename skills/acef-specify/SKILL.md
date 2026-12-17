---
name: acef-specify
version: 1.1.0
description: "Prepare requirements, design, and planning artifacts for ACEF brownfield large-feature work. Use when a route requires requirements/design/planning before implementation. Imports BMAD/Kiro/manual artifacts if they exist and does not regenerate them. If no artifacts exist, guides a lightweight requirements/design/planning flow and keeps traceability from requirements to stories/tasks."
---

# ACEF Specify

Use this skill for Route B large features or unclear work that has escalated beyond a small feature.

## Sources

- `../acef/references/ACEF_BROWNFIELD_ROUTES.md`
- `references/precode-goldfish-review.md`
- project adapter
- existing BMAD/Kiro/manual artifacts if present

## Rule

Generate once.

If BMAD/Kiro/manual requirements/design/tasks already exist, import and normalize them. Do not recreate the same content.

Use ACEF to normalize, trace, and check readiness. Do not run a second planning pipeline when a good artifact already
exists.

For Route B/full BMAD v2, `acef-specify` may import BMAD output only after the preflight artifact proves the real BMAD
conductor/skills resolved and ran. Artifact-shaped files are not proof of BMAD. If BMAD is missing, return `HALT` or
ask for an explicit non-BMAD lightweight exception; do not generate a BMAD-like substitute.

## Procedure

1. Confirm Route B or large/new-pattern route.
2. Read the preflight artifact. If it is missing, or its verdict is not `PASS`, stop and ask for the missing gate.
   For Route B, verify whether BMAD is available or halted; do not infer it from the route label.
3. Check existing artifacts:
   - brief
   - requirements
   - design/architecture
   - story map
   - epic/story/task breakdown
4. If artifacts exist:
   - map requirements to AC
   - map design to affected modules/contracts
   - map stories/tasks to requirements
5. If artifacts do not exist:
   - gather minimal brief
   - draft requirements with acceptance criteria
   - draft design focused on affected modules, data/API/UI flow, risks
   - split into stories/tasks
6. Add route readiness:
   - scope/non-goals
   - risks
   - golden neighbors
   - tests needed
   - open decisions
7. Run the pre-code fresh-context review (Goldfish gate) per `references/precode-goldfish-review.md` before marking
   the plan ready:
   - **Default (standard/medium-risk Route B):** 1 fresh-context reviewer (**Review B**), given only the frozen plan,
     original request, and repository code (plus maps if used) — no planning conversation, defense, or prior scores.
   - **High-risk Route B (payment/money, PII, security/auth, or major data-model/migration):** run **Review B** and
     unmodified **EGM Stage 9** (`google/elephant-goldfish-model@8c29f56`, path/commit recorded in
     `docs/ai/ACEF_PREFLIGHT.md`) in parallel, blind to each other, keeping `egm-style` findings separate from
     technical blockers. Leave EGM's internal Stage 9 checkpoint `PENDING`; the human owner makes the single readiness
     decision once in this ACEF record. If EGM is unavailable, record `EGM Stage 9: NOT RUN` and proceed only with
     explicit human-owner risk acceptance.
   - **Loop cap:** after addressing findings (or recording a reasoned objection), Goldfish re-checks **blockers only,
     at most once** (max 1 re-check round). Escalate any remaining blocker to the human owner.
   - Record the enforced isolation class (`tool-confined` or `transcript-audited`) as declared by the launcher in
     `docs/ai/ACEF_PREFLIGHT.md` (e.g. `- Reviewer isolation: tool-confined`); if undeclared and transcripts cannot be
     audited, record `unverified`. If no fresh-context reviewer can run, record `Pre-code review: NOT RUN` — never treat
     an in-context self-review as a pass.

## Traceability Format

Prefer this chain when creating or normalizing artifacts:

- `FR-###` for functional requirements
- `US-###` for user stories
- `SC-###` for scenarios / acceptance criteria
- task rows tagged with the related `FR/US/SC`

Acceptance criteria should use EARS-style wording when practical:

- WHEN {trigger}, THE {system} SHALL {response}
- IF {condition}, THEN THE {system} SHALL {response}

For brownfield changes, represent changes as deltas where useful:

- ADDED
- MODIFIED
- REMOVED

Tasks should include dependencies and test strategy when non-trivial.

## Output

Write the normalized `acef-specify` record to `docs/ai/ACEF_SPECIFY.md` by default, binding the `Pre-code review:`
block to the active `Run ID`, `Story`, and `Reviewed plan SHA-256` (compute with
`.acef/bin/acef-process-validator --repo . --plan-hash --spec docs/ai/ACEF_SPECIFY.md`). Verify with
`.acef/bin/acef-process-validator --check precode-review` (or `--spec <path>` for a standalone plan file; also enforced
by `lane-selection`, `lane-closeout`, `precommit-gate`, and `acef-next` before implementation):

```md
Route:
Existing artifacts:
Requirements summary:
Design summary:
Planning breakdown:
Traceability:
Open decisions:
Pre-code review: READY | REVISE | BLOCKED | PENDING | NOT RUN (mode, per-reviewer verdicts, isolation, report path, unresolved blockers)
Ready for implementation: yes/no
```

## Guards

- Do not turn small feature work into ceremony.
- Do not overwrite BMAD/Kiro artifacts without approval.
- Do not proceed to implementation if scope, AC, or affected modules are unclear.
- Do not mark `Ready for implementation: yes` while unresolved technical blockers remain or while the pre-code
  fresh-context review is `REVISE`, `BLOCKED`, `PENDING`, or `NOT RUN`, unless the human owner records an explicit
  risk-acceptance exception (note: EGM's internal Stage 9 gate staying `PENDING` does not block `yes` once technical
  blockers are cleared and the human owner signs off in this ACEF record).
- Do not treat route classification as permission to run the large-feature lane. Capability preflight must pass first.
- Do not treat trace IDs as bureaucracy; use them only to preserve requirement → story/scenario → task/test linkage.
