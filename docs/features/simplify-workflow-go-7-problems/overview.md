---
type: feature
id: simplify-workflow-go-7-problems
title: Simplify workflow.go (7 problems)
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

# Simplify workflow.go (7 problems)

## Idea

From the Project Audit.

- tools/cockpit-temporal/workflow.go:204: function too long, lines 658, limit 50
- tools/cockpit-temporal/workflow.go:204: function too complex, complexity 177, limit 10
- tools/cockpit-temporal/workflow.go:204: nesting too deep, levels 9, limit 4
- tools/cockpit-temporal/workflow.go: file too large, lines 885, limit 500
- tools/cockpit-temporal/workflow.go:137: function too complex, complexity 15, limit 10
- tools/cockpit-temporal/workflow.go: complex file that changes often, 14 changes in 12 months, complexity 216
- tools/cockpit-temporal/workflow.go:159: function too complex, complexity 14, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
