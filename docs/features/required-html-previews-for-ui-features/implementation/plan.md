---
type: plan
feature: required-html-previews-for-ui-features
title: Required HTML previews for UI features
issues:
  - id: I-1
    title: Track UI changes and eligibility for the existing-ready exemption
    summary: Record whether each feature changes what a user sees. Treat mixed UI and backend work as a UI change. Preserve the preview exemption for UI features already ready when the rule takes effect, including through backend-only revisions. End the exemption permanently at the first subsequent change to UI requirements.
    requirements: [AC-001, AC-005]
    decisions: [DEC-003]
  - id: I-2
    title: Generate or import a local HTML preview in Quick Feature
    summary: When a Quick Feature request describes a UI change and includes no HTML preview, generate the first preview from the description. For both supplied and generated previews, save the HTML and its required local assets in the feature folder and add a direct relative link to the overview. If generation fails or the link cannot open the HTML, retain an editable draft and identify the problem.
    requirements: [AC-002, AC-003, AC-004]
    decisions: [DEC-001]
  - id: I-3
    title: Include the working HTML prototype in Prototype Studio handoff
    summary: When Prototype Studio creates a UI feature, copy the prototype’s HTML and required local assets into the feature folder and link the overview directly to its entry page. Preserve navigation to affected screens and specified visual states. Verify that the copied preview opens from a fresh checkout without the original prototype folder, an application build, or a running application.
    requirements: [AC-002, AC-003]
    decisions: [DEC-002]
  - id: I-4
    title: Check the overview link on every readiness and handoff path
    summary: Apply the same preview check to every transition to ready and every implementation handoff, including handoff of an already-ready feature. When a preview is required, check only that the overview link opens an HTML file inside the feature folder. If it fails, block the transition, identify the missing or broken link or file, and leave the feature editable. Allow draft saves with incomplete previews and allow backend-only and exempt features to proceed without one.
    requirements: [AC-001, AC-002, AC-004, AC-005]
    decisions: [DEC-003, DEC-004]
  - id: I-5
    title: Review the rendered preview against the final UI requirements
    summary: Update the preview when discussion changes the proposed UI. Before handoff, require a reviewer to open the current preview, inspect styling and layout, and confirm that every new or visibly changed component appears in context. The reviewer must be able to reach each affected screen and every specified visually distinct state, including alternate states of a single control. Return the feature for correction if the preview is stale, lacks coverage, or renders incorrectly.
    requirements: [AC-003, AC-004, AC-005]
    decisions: [DEC-002, DEC-004]
updated: 2026-12-18
schema: 1
---

# Implementation plan — Required HTML previews for UI features

## I-1: Track UI changes and eligibility for the existing-ready exemption

Record whether each feature changes what a user sees. Treat mixed UI and backend work as a UI change. Preserve the preview exemption for UI features already ready when the rule takes effect, including through backend-only revisions. End the exemption permanently at the first subsequent change to UI requirements.

Requirements: AC-001, AC-005
Decisions: DEC-003

## I-2: Generate or import a local HTML preview in Quick Feature

When a Quick Feature request describes a UI change and includes no HTML preview, generate the first preview from the description. For both supplied and generated previews, save the HTML and its required local assets in the feature folder and add a direct relative link to the overview. If generation fails or the link cannot open the HTML, retain an editable draft and identify the problem.

Requirements: AC-002, AC-003, AC-004
Decisions: DEC-001

## I-3: Include the working HTML prototype in Prototype Studio handoff

When Prototype Studio creates a UI feature, copy the prototype’s HTML and required local assets into the feature folder and link the overview directly to its entry page. Preserve navigation to affected screens and specified visual states. Verify that the copied preview opens from a fresh checkout without the original prototype folder, an application build, or a running application.

Requirements: AC-002, AC-003
Decisions: DEC-002

## I-4: Check the overview link on every readiness and handoff path

Apply the same preview check to every transition to ready and every implementation handoff, including handoff of an already-ready feature. When a preview is required, check only that the overview link opens an HTML file inside the feature folder. If it fails, block the transition, identify the missing or broken link or file, and leave the feature editable. Allow draft saves with incomplete previews and allow backend-only and exempt features to proceed without one.

Requirements: AC-001, AC-002, AC-004, AC-005
Decisions: DEC-003, DEC-004

## I-5: Review the rendered preview against the final UI requirements

Update the preview when discussion changes the proposed UI. Before handoff, require a reviewer to open the current preview, inspect styling and layout, and confirm that every new or visibly changed component appears in context. The reviewer must be able to reach each affected screen and every specified visually distinct state, including alternate states of a single control. Return the feature for correction if the preview is stale, lacks coverage, or renders incorrectly.

Requirements: AC-003, AC-004, AC-005
Decisions: DEC-002, DEC-004
