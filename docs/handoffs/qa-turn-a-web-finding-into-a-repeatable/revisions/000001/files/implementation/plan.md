---
type: plan
feature: qa-turn-a-web-finding-into-a-repeatable
title: Export a web QA finding as a repeatable Playwright regression test
issues:
  - id: I-1
    title: Prepare and repair recorded browser steps
    summary: Add “Save as regression test” to a web finding. Preserve the replayable steps of the single-user, single-browser flow in their recorded order. For each incomplete step, identify the missing locator or test value and let the developer supply it. Prefer stable locators such as role with accessible name or test ID, and surface ambiguous matches for the developer to resolve before replay.
    requirements: [REQ-001]
    decisions: [DEC-017]
  - id: I-2
    title: Define the expected result for the finding
    summary: Let the developer specify a behavioral or DOM assertion, or approve a reference screenshot that shows the expected appearance of the affected region. For a visual check, capture the region, rendering settings and allowed difference alongside the approved image. Keep the finding in the QA feed and block export while it lacks a measurable expectation.
    requirements: [REQ-001]
    decisions: [DEC-019]
  - id: I-3
    title: Establish external state before every replay
    summary: For a scenario that requires state prepared outside the browser, require a developer-supplied, non-interactive setup command and identify the project team as its maintainer. Explain the missing prerequisite and block export if the command is absent. Run it before the recorded actions during pre-export replay and every local or CI run. If it changes production data, obtain matching approval before invoking it. If it fails, report a setup failure and stop before the first browser action.
    requirements: [REQ-001]
    decisions: [DEC-018, DEC-016]
  - id: I-4
    title: Enforce per-run approval for production changes
    summary: Require fresh approval for each standalone replay that changes production data. The developer confirms a local run, and an authorized participant approves a specific CI job run. Both paths must work without a model or MarkView session. Verify that approval matches the run, production target and intended changes. Cover matching, missing and mismatched approvals for both a setup command that writes production data and a flow whose first write occurs in the browser.
    requirements: [REQ-001]
    decisions: [DEC-016, DEC-018]
  - id: I-5
    title: Verify the reported failure on the buggy revision before export
    summary: Once the steps are complete, the expectation is measurable and any required setup command is present, let the developer replay the scenario on the buggy revision. Enable export only when that replay reaches the selected assertion or approved screenshot comparison and fails there. A passing check, failed setup or earlier browser error leaves export blocked. An edit to the steps, setup or expectation requires verification of the edited scenario.
    requirements: [REQ-001]
    decisions: [DEC-017, DEC-018, DEC-019]
  - id: I-6
    title: Export the standalone test and verify it against both revisions
    summary: Generate a readable Playwright test containing the verified steps, an explicit expected result and a link to the finding or bug. Preserve the required setup and production approval behavior, and keep credentials and recorded session secrets out of generated files. For visual tests, include the approved image, capture region, rendering settings and allowed difference. Provide local and CI run instructions and verify them without a model or MarkView session. Demonstrate that the same exported test fails at its intended check on the buggy revision and passes on the fixed revision, covering both assertion-based and regional screenshot tests locally and in CI.
    requirements: [REQ-001]
    decisions: [DEC-016, DEC-017, DEC-018, DEC-019]
updated: 2026-12-07
schema: 1
---

# Implementation plan — QA: turn a web finding into a repeatable Playwright regression test

## I-1: Prepare and repair recorded browser steps

Add “Save as regression test” to a web finding. Preserve the replayable steps of the single-user, single-browser flow in their recorded order. For each incomplete step, identify the missing locator or test value and let the developer supply it. Prefer stable locators such as role with accessible name or test ID, and surface ambiguous matches for the developer to resolve before replay.

Requirements: REQ-001
Decisions: DEC-017

## I-2: Define the expected result for the finding

Let the developer specify a behavioral or DOM assertion, or approve a reference screenshot that shows the expected appearance of the affected region. For a visual check, capture the region, rendering settings and allowed difference alongside the approved image. Keep the finding in the QA feed and block export while it lacks a measurable expectation.

Requirements: REQ-001
Decisions: DEC-019

## I-3: Establish external state before every replay

For a scenario that requires state prepared outside the browser, require a developer-supplied, non-interactive setup command and identify the project team as its maintainer. Explain the missing prerequisite and block export if the command is absent. Run it before the recorded actions during pre-export replay and every local or CI run. If it changes production data, obtain matching approval before invoking it. If it fails, report a setup failure and stop before the first browser action.

Requirements: REQ-001
Decisions: DEC-018, DEC-016

## I-4: Enforce per-run approval for production changes

Require fresh approval for each standalone replay that changes production data. The developer confirms a local run, and an authorized participant approves a specific CI job run. Both paths must work without a model or MarkView session. Verify that approval matches the run, production target and intended changes. Cover matching, missing and mismatched approvals for both a setup command that writes production data and a flow whose first write occurs in the browser.

Requirements: REQ-001
Decisions: DEC-016, DEC-018

## I-5: Verify the reported failure on the buggy revision before export

Once the steps are complete, the expectation is measurable and any required setup command is present, let the developer replay the scenario on the buggy revision. Enable export only when that replay reaches the selected assertion or approved screenshot comparison and fails there. A passing check, failed setup or earlier browser error leaves export blocked. An edit to the steps, setup or expectation requires verification of the edited scenario.

Requirements: REQ-001
Decisions: DEC-017, DEC-018, DEC-019

## I-6: Export the standalone test and verify it against both revisions

Generate a readable Playwright test containing the verified steps, an explicit expected result and a link to the finding or bug. Preserve the required setup and production approval behavior, and keep credentials and recorded session secrets out of generated files. For visual tests, include the approved image, capture region, rendering settings and allowed difference. Provide local and CI run instructions and verify them without a model or MarkView session. Demonstrate that the same exported test fails at its intended check on the buggy revision and passes on the fixed revision, covering both assertion-based and regional screenshot tests locally and in CI.

Requirements: REQ-001
Decisions: DEC-016, DEC-017, DEC-018, DEC-019
