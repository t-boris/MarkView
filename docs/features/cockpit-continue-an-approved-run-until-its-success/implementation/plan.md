---
type: plan
feature: cockpit-continue-an-approved-run-until-its-success
title: "Cockpit: Continue approved runs until success is verified"
issues:
  - id: I-1
    title: Use fresh evidence to select the next authorized remedy
    summary: After the primary remedy and alternative A fail, try preauthorized, untried fallback B exactly once when evidence obtained after both failures supports its applicability and an authorized attempt remains. After trying B, recheck the original prerequisite. Add paired regression tests with three authorized attempts that verify B runs once with qualifying evidence and is skipped without it.
    requirements: [REQ-001]
    decisions: [DEC-039]
  - id: I-2
    title: Route repair failures and authentication challenges correctly
    summary: Use the tool’s typed failure cause when available. Keep a lint failure that explicitly requires no credentials on the repair path when repair is authorized. For a genuine authentication challenge, pause with one specific request. Test both outcomes through the run’s failure handling path.
    requirements: [REQ-001]
    decisions: []
  - id: I-3
    title: Recover and recheck missing criteria after final verification
    summary: Keep final verification read-only and feed recoverable missing criteria back into the same run after the last planned step. Within existing limits, gather fresh evidence or invoke an already authorized repair path such as CI recovery, then recheck the missing criterion. Add a regression test that exercises recovery and rechecking while verifying that completed steps and their evidence survive.
    requirements: [REQ-001]
    decisions: [DEC-038]
  - id: I-4
    title: Gate new writes and resume after owner handoff
    summary: Produce an actionable handoff when the run exhausts its budget, encounters unknown side effects, or needs new approval. Identify the specific blocker and the input needed to proceed. Require owner approval before any new write action and, when the owner’s response allows continuation, resume with the same run ID, history, completed steps, and evidence. Verify that the write waits for approval and that resumption preserves run state.
    requirements: [REQ-001]
    decisions: [DEC-038]
  - id: I-5
    title: Measure unattended completion and retry-only recovery
    summary: Evaluate the change using verified unattended completions and pauses resolved by retry alone. Define how to count each outcome and compare the results with a baseline using equivalent run scenarios.
    requirements: [REQ-001]
    decisions: []
updated: 2026-12-07
schema: 1
---

# Implementation plan — Cockpit: continue an approved run until its success criteria are verified

## I-1: Use fresh evidence to select the next authorized remedy

After the primary remedy and alternative A fail, try preauthorized, untried fallback B exactly once when evidence obtained after both failures supports its applicability and an authorized attempt remains. After trying B, recheck the original prerequisite. Add paired regression tests with three authorized attempts that verify B runs once with qualifying evidence and is skipped without it.

Requirements: REQ-001
Decisions: DEC-039

## I-2: Route repair failures and authentication challenges correctly

Use the tool’s typed failure cause when available. Keep a lint failure that explicitly requires no credentials on the repair path when repair is authorized. For a genuine authentication challenge, pause with one specific request. Test both outcomes through the run’s failure handling path.

Requirements: REQ-001

## I-3: Recover and recheck missing criteria after final verification

Keep final verification read-only and feed recoverable missing criteria back into the same run after the last planned step. Within existing limits, gather fresh evidence or invoke an already authorized repair path such as CI recovery, then recheck the missing criterion. Add a regression test that exercises recovery and rechecking while verifying that completed steps and their evidence survive.

Requirements: REQ-001
Decisions: DEC-038

## I-4: Gate new writes and resume after owner handoff

Produce an actionable handoff when the run exhausts its budget, encounters unknown side effects, or needs new approval. Identify the specific blocker and the input needed to proceed. Require owner approval before any new write action and, when the owner’s response allows continuation, resume with the same run ID, history, completed steps, and evidence. Verify that the write waits for approval and that resumption preserves run state.

Requirements: REQ-001
Decisions: DEC-038

## I-5: Measure unattended completion and retry-only recovery

Evaluate the change using verified unattended completions and pauses resolved by retry alone. Define how to count each outcome and compare the results with a baseline using equivalent run scenarios.

Requirements: REQ-001
