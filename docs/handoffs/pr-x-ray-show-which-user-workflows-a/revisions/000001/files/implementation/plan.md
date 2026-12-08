---
type: plan
feature: pr-x-ray-show-which-user-workflows-a
title: PR X-Ray workflow impact and linked QA scenarios
issues:
  - id: I-1
    title: Detect direct workflow impact from revision-verified source ranges
    summary: Verify saved source ranges against the PR base or head, or map them reliably to the applicable revision. Match deletions on the base side and additions on the head side, accounting for moved lines. Return confirmed overlaps with supporting diff locations, omit unverified line-number matches, and mark a workflow's coverage incomplete if any saved range cannot be resolved on either side. Use a historical regression or equivalent fixture to verify both an overlapping change and an unrelated edit in the same file.
    requirements: [REQ-001]
    decisions: [DEC-001]
  - id: I-2
    title: Trace indirect workflow impact through static calls and references
    summary: Trace static calls and references from code cited by a specific workflow step to changed code. Return an indirect hit only when every link in the path can be shown, and include the supporting diff location. Add fixtures where a changed shared helper outside the saved ranges produces an indirect hit through a traceable path and where a file-level dependency alone produces no hit.
    requirements: [REQ-001]
    decisions: [DEC-003]
  - id: I-3
    title: Manage persistent QA scenario links in Process Explorer
    summary: Let team members select an existing QA scenario for a step in Process Explorer, replace it, or remove the link. Persist each association in the project using stable step and scenario identifiers. Verify after app restart that a created link resolves, a replaced link resolves to the new scenario, and a removed link remains absent.
    requirements: [REQ-001]
    decisions: [DEC-002]
  - id: I-4
    title: Show workflow impact evidence and coverage in PR X-Ray
    summary: Display the affected workflow and step with a supporting diff link for each hit. Label direct and indirect hits separately and show every link in each indirect path. Identify stale source evidence and each workflow with incomplete coverage while preserving all confirmed direct hits. Verify that “No affected workflows found” appears only when coverage is complete and neither type of hit exists.
    requirements: [REQ-001]
    decisions: [DEC-001, DEC-003]
  - id: I-5
    title: Open linked QA scenarios from affected steps in PR X-Ray
    summary: Resolve each affected step's saved QA association in PR X-Ray. Display the linked scenario and let the reviewer open it directly from the step. Show and verify distinct states for a step with no saved link and a step whose saved link points to a deleted scenario.
    requirements: [REQ-001]
    decisions: [DEC-002]
updated: 2026-12-07
schema: 1
---

# Implementation plan — PR X-Ray: show which user workflows a change affects and what to test

## I-1: Detect direct workflow impact from revision-verified source ranges

Verify saved source ranges against the PR base or head, or map them reliably to the applicable revision. Match deletions on the base side and additions on the head side, accounting for moved lines. Return confirmed overlaps with supporting diff locations, omit unverified line-number matches, and mark a workflow's coverage incomplete if any saved range cannot be resolved on either side. Use a historical regression or equivalent fixture to verify both an overlapping change and an unrelated edit in the same file.

Requirements: REQ-001
Decisions: DEC-001

## I-2: Trace indirect workflow impact through static calls and references

Trace static calls and references from code cited by a specific workflow step to changed code. Return an indirect hit only when every link in the path can be shown, and include the supporting diff location. Add fixtures where a changed shared helper outside the saved ranges produces an indirect hit through a traceable path and where a file-level dependency alone produces no hit.

Requirements: REQ-001
Decisions: DEC-003

## I-3: Manage persistent QA scenario links in Process Explorer

Let team members select an existing QA scenario for a step in Process Explorer, replace it, or remove the link. Persist each association in the project using stable step and scenario identifiers. Verify after app restart that a created link resolves, a replaced link resolves to the new scenario, and a removed link remains absent.

Requirements: REQ-001
Decisions: DEC-002

## I-4: Show workflow impact evidence and coverage in PR X-Ray

Display the affected workflow and step with a supporting diff link for each hit. Label direct and indirect hits separately and show every link in each indirect path. Identify stale source evidence and each workflow with incomplete coverage while preserving all confirmed direct hits. Verify that “No affected workflows found” appears only when coverage is complete and neither type of hit exists.

Requirements: REQ-001
Decisions: DEC-001, DEC-003

## I-5: Open linked QA scenarios from affected steps in PR X-Ray

Resolve each affected step's saved QA association in PR X-Ray. Display the linked scenario and let the reviewer open it directly from the step. Show and verify distinct states for a step with no saved link and a step whose saved link points to a deleted scenario.

Requirements: REQ-001
Decisions: DEC-002
