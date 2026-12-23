---
type: feature
id: project-audit-clean-architecture-and-clean-code-check
title: "Project Audit: Clean Architecture and Clean Code check for any project"
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-22
provenance: Created by an AI agent through MarkView from Owner request 2026-12-22; docs/architecture/clean-code-audit-2026-12.md
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: partial
  Data Model: partial
  Notifications: n/a
  Security: partial
  Analytics: n/a
  Dependencies: partial
  Acceptance Criteria: partial
schema: 1
ui_change: yes
priority: high
updated: 2026-12-23
---

# Project Audit: Clean Architecture and Clean Code check for any project

## Idea

Problem: MarkView can show how a project is built (X-Ray, Code Organism) but cannot say where it is unhealthy. The audit of MarkView 7.66.2 (docs/architecture/clean-code-audit-2026-12.md) was done by hand in a terminal session: measure, rank hotspots, read the worst places by a rubric, verify, list findings with evidence. The owner wants that same check as a function of MarkView, run on demand in any project he opens.

Who needs it: the owner of a project opened in MarkView who wants to find and then fix architecture and code-quality problems, with the assistant doing the fixing.

Scope: an Audit tool tab. (1) Deterministic measurement with no installation: per-function length, cyclomatic complexity and parameter count, file and type size, for the languages MarkView already reads; git churn; hotspots = churn x complexity; dependency-rule violations between the layers of the project. Conventional thresholds. Installed external tools (lizard, jscpd, Periphery, SwiftLint, ESLint) are an optional addition, never required. Local only, nothing in CI. (2) A semantic pass run only on request: the project's assistant reads the hotspots by a Clean Architecture / Clean Code rubric and returns findings with severity, effort, evidence (file and line) and an acceptance count; a second pass verifies each finding against the code. (3) For every finding the person chooses: keep it in the report, record it as a feature or bug, or hand it to an assistant to fix. (4) Later: control numbers kept between runs to show whether the project got better or worse.

Out of scope: automatic fixing without the person's choice, running in CI, changing the project's lint configuration.

## Problem

## Scope

## Preview

[Open the HTML preview](preview/redesign.html)
