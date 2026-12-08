---
type: plan
feature: pr-x-ray-show-which-user-workflows-a
title: PR X-Ray Workflow Impact and QA Scenarios
issues:
  - id: I-1
    title: Detect direct workflow impact from revision-verified source ranges
    summary: Verify saved source ranges against the PR base or head and map ranges across line movement when the mapping is reliable. Intersect deletions with base-side ranges and additions with head-side ranges, retaining the supporting diff location for each confirmed direct hit. Return unresolved ranges as coverage gaps and exclude unverified overlaps. Use a single regression fixture to verify that an overlapping change produces a direct hit and an unrelated change in the same file does not.
    requirements: [REQ-001]
    decisions: [DEC-001]
  - id: I-2
    title: Trace indirect workflow impact through static dependencies
    summary: Starting from code cited by a specific workflow step, search for a static chain of calls or references to changed code. Return an indirect hit with every link in the chain and the supporting diff location only when the full path can be shown. Verify that a changed shared helper outside the saved ranges produces an indirect hit when a traceable path exists and that a file-level dependency alone produces no hit.
    requirements: [REQ-001]
    decisions: [DEC-003]
  - id: I-3
    title: Manage persistent QA scenario links in Process Explorer
    summary: In Process Explorer, let a team member select an existing QA scenario for a workflow step, replace the selection, or remove the link. Persist the association in the project using stable step and scenario identifiers. Verify after app restart that created and replaced links resolve to the selected scenario and that removed links remain absent.
    requirements: [REQ-001]
    decisions: [DEC-002]
  - id: I-4
    title: Present workflow impact evidence and coverage in PR X-Ray
    summary: In PR X-Ray, show the workflow, step, and supporting diff link for each hit. Label direct and indirect hits separately and display every link in each indirect path. Identify stale source evidence and mark each workflow with any unresolved range as having incomplete coverage. Verify that confirmed direct hits remain visible alongside coverage gaps and that “No affected workflows found” appears only when coverage is complete and both hit lists are empty.
    requirements: [REQ-001]
    decisions: [DEC-001, DEC-003]
  - id: I-5
    title: Display and open linked QA scenarios from affected steps
    summary: "Resolve each affected step’s saved QA scenario link in PR X-Ray. Display the scenario and let the reviewer open it directly from the step. Verify three reviewer-visible outcomes for both direct and indirect hits: an existing scenario can be opened, a step with no saved link shows the no-link state, and a link to a deleted scenario shows a distinct state."
    requirements: [REQ-001]
    decisions: [DEC-002]
updated: 2026-12-07
schema: 1
---

# Implementation plan — PR X-Ray: show which user workflows a change affects and what to test

## I-1: Detect direct workflow impact from revision-verified source ranges

Verify saved source ranges against the PR base or head and map ranges across line movement when the mapping is reliable. Intersect deletions with base-side ranges and additions with head-side ranges, retaining the supporting diff location for each confirmed direct hit. Return unresolved ranges as coverage gaps and exclude unverified overlaps. Use a single regression fixture to verify that an overlapping change produces a direct hit and an unrelated change in the same file does not.

Requirements: REQ-001
Decisions: DEC-001

## I-2: Trace indirect workflow impact through static dependencies

Starting from code cited by a specific workflow step, search for a static chain of calls or references to changed code. Return an indirect hit with every link in the chain and the supporting diff location only when the full path can be shown. Verify that a changed shared helper outside the saved ranges produces an indirect hit when a traceable path exists and that a file-level dependency alone produces no hit.

Requirements: REQ-001
Decisions: DEC-003

## I-3: Manage persistent QA scenario links in Process Explorer

In Process Explorer, let a team member select an existing QA scenario for a workflow step, replace the selection, or remove the link. Persist the association in the project using stable step and scenario identifiers. Verify after app restart that created and replaced links resolve to the selected scenario and that removed links remain absent.

Requirements: REQ-001
Decisions: DEC-002

## I-4: Present workflow impact evidence and coverage in PR X-Ray

In PR X-Ray, show the workflow, step, and supporting diff link for each hit. Label direct and indirect hits separately and display every link in each indirect path. Identify stale source evidence and mark each workflow with any unresolved range as having incomplete coverage. Verify that confirmed direct hits remain visible alongside coverage gaps and that “No affected workflows found” appears only when coverage is complete and both hit lists are empty.

Requirements: REQ-001
Decisions: DEC-001, DEC-003

## I-5: Display and open linked QA scenarios from affected steps

Resolve each affected step’s saved QA scenario link in PR X-Ray. Display the scenario and let the reviewer open it directly from the step. Verify three reviewer-visible outcomes for both direct and indirect hits: an existing scenario can be opened, a step with no saved link shows the no-link state, and a link to a deleted scenario shows a distinct state.

Requirements: REQ-001
Decisions: DEC-002
