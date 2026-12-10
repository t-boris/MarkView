---
type: plan
feature: code-organism
title: Code Organism
issues:
  - id: I-1
    title: Build the language-independent program model
    summary: Build the program model from a selected Git revision or a captured test snapshot. Reuse X-Ray recognition to model modules, files, and recognized functions with stable identities, containment, language, and snapshot-specific source locations. Include unparsed files, report recognition precision per language, and distinguish confirmed imports from inferred type references while retaining their evidence lines. Verify the model on three repositories in different languages without language-specific setup.
    requirements: [REQ-001]
    decisions: [DEC-001, DEC-003, DEC-007]
  - id: I-2
    title: Capture and reopen source snapshots for locally edited tests
    summary: Define how the test runner captures and identifies the exact locally edited source used by a test, including untracked files it uses. Persist that source under a snapshot identity distinct from the base commit and from different captured content at the same commit. Specify how the recording manifest identifies the snapshot and verify that source navigation still opens the captured file at the recorded location after the working tree changes.
    requirements: [REQ-001, REQ-003, REQ-004]
    decisions: [DEC-006, DEC-007]
  - id: I-3
    title: Render and navigate the 3D organism in X-Ray
    summary: Add the Organism view alongside Code, Structure, and Process in X-Ray. Use plain JavaScript and Three.js bundled through tools/web-vendor, subject to the dependency approval recorded in DEC-005. Render organs, nested cells, entry ports, and aggregated dependency vessels using the specified scaling and detail rules. Open snapshot source from cells and dependency evidence, keep names and source accessible with labels hidden, and filter folder scope to descendants and dependencies with both endpoints in scope. Measure orbiting performance against the proposed 30 FPS target on the reference Mac Studio with a repository of about 100,000 lines.
    requirements: [REQ-001, REQ-002]
    decisions: [DEC-003, DEC-005, DEC-011]
  - id: I-4
    title: Preserve organism layout and camera across sessions and revisions
    summary: Persist coordinates and camera per source snapshot, together with the Git revision, analyzer version, and visual rules version. Restore them on reopen and reuse the geometry when switching recordings or changing folder scope. Carry positions forward across revisions with line-independent identity matching, preserve positions for Git-reported moves, treat ambiguous matches as removals and additions, and place new functions and modules according to the specified rules. Verify the revision and folder transitions on the reference repositories.
    requirements: [REQ-003]
    decisions: [DEC-001, DEC-007, DEC-011]
  - id: I-5
    title: Define and validate the OpenTelemetry recording contract
    summary: Import local recording folders containing OTLP JSON spans and a versioned manifest, validate the declared Git revision and any required edited-source snapshot identity, and bind the recording to the verified snapshot. Finalize the proposed playback signal encoding and specify the wire fields, types, and validation rules for recording start, step key, and attempt number. Preserve span timing, status, trace context, events, attributes, and links for playback and comparison.
    requirements: [REQ-004]
    decisions: [DEC-004, DEC-006, DEC-007, DEC-009, DEC-010]
  - id: I-6
    title: Resolve spans to snapshot source and persist their mappings
    summary: Resolve spans against the recording's bound snapshot using project service-and-operation mappings first, standard OpenTelemetry code attributes second, and a valid service-only mapping to one module last. Persist the resolutions with the imported recording so later configuration edits leave replay unchanged. Expose source navigation at the resolved precision and retain spans without a unique target for timeline display.
    requirements: [REQ-004]
    decisions: [DEC-001, DEC-004, DEC-007, DEC-008]
  - id: I-7
    title: Replay recorded timing and causality
    summary: Replay recorded timing and causality over the saved organism using the imported source mappings. Show overlapping spans, separate message events with connections supported by recorded causality, explicitly linked retry pulses, recorded waiting intervals, and inspectable error markers. Distinguish observed but unmapped spans from gaps in observation, and support pause, speed control, next-event stepping, and seeking that restores the state at the selected instant.
    requirements: [REQ-005]
    decisions: [DEC-004, DEC-008, DEC-009]
  - id: I-8
    title: Compare same-snapshot recordings and verify the payment scenario
    summary: Compare two recordings of the same snapshot on one map and camera, aligning their starts at elapsed time zero and pairing spans only when step key and attempt number identify a unique counterpart. Show shared and run-specific steps, divergence, messages, waits, and repeated visits, with a visual cue alongside color and drill-down to spans and snapshot source. Verify playback and comparison with two conforming payment recordings supplied by one team service, including reordered parallel steps, an extra unpaired retry, and its timing. Verify separately that divergence navigation opens captured untracked source after working-tree edits.
    requirements: [REQ-005, REQ-006]
    decisions: [DEC-004, DEC-007, DEC-009, DEC-010]
updated: 2026-12-10
schema: 1
---

# Implementation plan — Code Organism

## I-1: Build the language-independent program model

Build the program model from a selected Git revision or a captured test snapshot. Reuse X-Ray recognition to model modules, files, and recognized functions with stable identities, containment, language, and snapshot-specific source locations. Include unparsed files, report recognition precision per language, and distinguish confirmed imports from inferred type references while retaining their evidence lines. Verify the model on three repositories in different languages without language-specific setup.

Requirements: REQ-001
Decisions: DEC-001, DEC-003, DEC-007

## I-2: Capture and reopen source snapshots for locally edited tests

Define how the test runner captures and identifies the exact locally edited source used by a test, including untracked files it uses. Persist that source under a snapshot identity distinct from the base commit and from different captured content at the same commit. Specify how the recording manifest identifies the snapshot and verify that source navigation still opens the captured file at the recorded location after the working tree changes.

Requirements: REQ-001, REQ-003, REQ-004
Decisions: DEC-006, DEC-007

## I-3: Render and navigate the 3D organism in X-Ray

Add the Organism view alongside Code, Structure, and Process in X-Ray. Use plain JavaScript and Three.js bundled through tools/web-vendor, subject to the dependency approval recorded in DEC-005. Render organs, nested cells, entry ports, and aggregated dependency vessels using the specified scaling and detail rules. Open snapshot source from cells and dependency evidence, keep names and source accessible with labels hidden, and filter folder scope to descendants and dependencies with both endpoints in scope. Measure orbiting performance against the proposed 30 FPS target on the reference Mac Studio with a repository of about 100,000 lines.

Requirements: REQ-001, REQ-002
Decisions: DEC-003, DEC-005, DEC-011

## I-4: Preserve organism layout and camera across sessions and revisions

Persist coordinates and camera per source snapshot, together with the Git revision, analyzer version, and visual rules version. Restore them on reopen and reuse the geometry when switching recordings or changing folder scope. Carry positions forward across revisions with line-independent identity matching, preserve positions for Git-reported moves, treat ambiguous matches as removals and additions, and place new functions and modules according to the specified rules. Verify the revision and folder transitions on the reference repositories.

Requirements: REQ-003
Decisions: DEC-001, DEC-007, DEC-011

## I-5: Define and validate the OpenTelemetry recording contract

Import local recording folders containing OTLP JSON spans and a versioned manifest, validate the declared Git revision and any required edited-source snapshot identity, and bind the recording to the verified snapshot. Finalize the proposed playback signal encoding and specify the wire fields, types, and validation rules for recording start, step key, and attempt number. Preserve span timing, status, trace context, events, attributes, and links for playback and comparison.

Requirements: REQ-004
Decisions: DEC-004, DEC-006, DEC-007, DEC-009, DEC-010

## I-6: Resolve spans to snapshot source and persist their mappings

Resolve spans against the recording's bound snapshot using project service-and-operation mappings first, standard OpenTelemetry code attributes second, and a valid service-only mapping to one module last. Persist the resolutions with the imported recording so later configuration edits leave replay unchanged. Expose source navigation at the resolved precision and retain spans without a unique target for timeline display.

Requirements: REQ-004
Decisions: DEC-001, DEC-004, DEC-007, DEC-008

## I-7: Replay recorded timing and causality

Replay recorded timing and causality over the saved organism using the imported source mappings. Show overlapping spans, separate message events with connections supported by recorded causality, explicitly linked retry pulses, recorded waiting intervals, and inspectable error markers. Distinguish observed but unmapped spans from gaps in observation, and support pause, speed control, next-event stepping, and seeking that restores the state at the selected instant.

Requirements: REQ-005
Decisions: DEC-004, DEC-008, DEC-009

## I-8: Compare same-snapshot recordings and verify the payment scenario

Compare two recordings of the same snapshot on one map and camera, aligning their starts at elapsed time zero and pairing spans only when step key and attempt number identify a unique counterpart. Show shared and run-specific steps, divergence, messages, waits, and repeated visits, with a visual cue alongside color and drill-down to spans and snapshot source. Verify playback and comparison with two conforming payment recordings supplied by one team service, including reordered parallel steps, an extra unpaired retry, and its timing. Verify separately that divergence navigation opens captured untracked source after working-tree edits.

Requirements: REQ-005, REQ-006
Decisions: DEC-004, DEC-007, DEC-009, DEC-010
