---
type: feature
id: code-organism
title: Code Organism
status: backlog
owner: Boris Tsekinovsky
created: 2026-12-10
provenance: Created from the feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: known
  Data Model: known
  Notifications: n/a
  Security: known
  Analytics: n/a
  Dependencies: partial
  Acceptance Criteria: partial
schema: 1
understanding_notes:
  Problem: Developers need one stable organic picture of a repository in any language, and need to see real runs and their differences on it, linked to the code.
  Target Users: Developers who explore a large or unfamiliar repository in any language and investigate its behaviour through recorded test runs.
  Primary Workflow: Open the Organism view in X-Ray, drill into organs and cells and open the source; import a recording, replay it, compare two runs and open the source at the recorded revision.
  Permissions: Local access to the chosen repository and to the test recordings.
  Failure Scenarios: Gaps for unobserved segments, a whole organ or file lit for coarse mapping, files-only precision for languages without recognized declarations, and removal plus addition for ambiguous matches.
  Data Model: Modules, files and functions with stable identities, confirmed and inferred dependencies with their source lines, a revision snapshot with coordinates, scenario recordings and span data.
  Notifications: Feedback in the view while the organism is built and while a recording is imported and replayed.
  Security: Source and recordings are processed locally on the developer's machine.
  Analytics: Traces serve to analyse code execution. No product usage analytics.
  Dependencies: X-Ray's scanner and per-language recognizers, OpenTelemetry recordings with code attributes, and a 3D renderer (Three.js proposed in DEC-005, awaiting approval).
  Acceptance Criteria: Language independence, geometry stability and two-run checks are defined. Acceptance runs on one instrumented team service (Q-002). 100,000 lines and 30 FPS remain proposed targets.
questions_left: 2
issue: "#509"
updated: 2026-12-10
---

# Code Organism

## Idea

Show a local repository in any programming language as a living organism: modules are organs, files and functions are cells inside them, and dependencies are vessels between organs. The organism keeps its shape across sessions and commits, so a developer learns the geography of a system once and recognizes it afterwards. Every organ, cell and vessel opens the exact source behind it.

On top of the same organism, recorded executions (OpenTelemetry traces from local tests) replay as light pulses and two runs can be compared in one view, down to the span and the source line at the recorded revision.

The original request used a Go payment service with two test runs as its example. The feature is not tied to Go: Go, Python, Swift or any other language MarkView opens gets the same organism, at the precision MarkView recognizes for that language (DEC-001).

## Problem

MarkView can show source structure and infer workflows from code, but its graphs are flat and are laid out again as the view changes. A developer cannot learn the shape of a repository once and recognize it the next day or after the next commit. Nor can they see a real execution (its timing, its retries, the point where two runs diverge) on that same shape and follow it to the source. This has to work for whatever language the repository is written in, as the rest of MarkView does.

## Scope

In scope — a local repository in any language MarkView opens; an Organism view in X-Ray with modules, files, recognized functions and the dependencies X-Ray resolves; revision-specific snapshots with stable positions and camera; import of OpenTelemetry spans recorded by local tests, mapped through the standard code attributes; replay and two-trace comparison on one snapshot. Acceptance uses one instrumented team service and two payment runs. Out of scope — a function-level call graph and interface dispatch (a later step, DEC-003), multi-service deployments, live production trace collection, comparison across different snapshots, and reconstruction of internal calls from uninstrumented execution.

## Existing behaviour

- X-Ray already offers Code, Structure and Process views. Code groups source by responsibility, Structure shows folders, files and imports, and Process presents source-derived workflows with drill-down and citations. (`docs/architecture/modules/architecture-and-xray.md`)
- The scanner walks the files of every code language MarkView recognizes and organizes its graph around folders, files and imports. It resolves import statements for 12 languages (JavaScript, TypeScript, HTML, Python, Go, Rust, C, C++, Objective-C, Objective-C++, Ruby, Swift) and type-name references for Swift, Java, Kotlin, Scala, C#, Dart and Objective-C. Its metrics find function declarations in 19 languages. (`MarkView/Models/Architecture/ArchitectureScanner.swift`)
- The existing Trace a Scenario action uses DiagramAI to infer a sequence from selected source files, validates source citations and saves the resulting sequence. (`MarkView/Models/Architecture/ArchitectureStore.swift`)
- X-Ray renders a 2D Cytoscape graph with ELK layout, zoom and expandable containers. The renderer can reuse node positions within a render cycle and can run layout again as the view changes. (`MarkView/Resources/Editor/js/markview-architecture-graph.js`)
- X-Ray already opens source files at a selected line or range through the native workspace. (`MarkView/Models/Architecture/CodeAndXRayCoordinator.swift`)
- PR X-Ray already materializes source from a fetched PR head or a deletion baseline into a local cache for the source viewer. (`MarkView/Models/Architecture/ChangeReviewStore.swift`)
- End-to-End QA records its own web, native and HTTP API scenario runs, with run reports and video evidence. The documented run workflow is separate from importing OpenTelemetry spans recorded by a project's own tests. (`docs/architecture/modules/end-to-end-qa.md`)
