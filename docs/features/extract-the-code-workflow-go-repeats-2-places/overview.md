---
type: feature
id: extract-the-code-workflow-go-repeats-2-places
title: Extract the code workflow.go repeats (2 places)
status: done
owner: Boris Tsekinovsky
created: 2026-12-23
provenance: Created manually
understanding:
  Problem: unknown
  Target Users: unknown
  Primary Workflow: unknown
  Permissions: unknown
  Failure Scenarios: unknown
  Data Model: unknown
  Notifications: unknown
  Security: unknown
  Analytics: unknown
  Dependencies: unknown
  Acceptance Criteria: unknown
schema: 1
ui_change: no
updated: 2026-12-24
---

# Extract the code workflow.go repeats (2 places)

## Idea

From the Project Audit.

- tools/cockpit-temporal/workflow.go:616: repeated block, 29 lines also in tools/cockpit-temporal/workflow.go:791
- tools/cockpit-temporal/workflow.go:711: repeated block, 27 lines also in tools/cockpit-temporal/workflow.go:803

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
