---
type: feature
id: simplify-workflow-test-go-46-problems
title: Simplify workflow_test.go (46 problems)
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

# Simplify workflow_test.go (46 problems)

## Idea

From the Project Audit.

- tools/cockpit-temporal/workflow_test.go: file too large, lines 1527, limit 500
- tools/cockpit-temporal/workflow_test.go:1247: function too complex, complexity 38, limit 10
- tools/cockpit-temporal/workflow_test.go:1087: function too complex, complexity 28, limit 10
- tools/cockpit-temporal/workflow_test.go:421: function too complex, complexity 27, limit 10
- tools/cockpit-temporal/workflow_test.go:515: nesting too deep, levels 7, limit 4
- tools/cockpit-temporal/workflow_test.go:1087: function too long, lines 90, limit 50
- tools/cockpit-temporal/workflow_test.go:1247: function too long, lines 82, limit 50
- tools/cockpit-temporal/workflow_test.go:797: function too long, lines 72, limit 50
- tools/cockpit-temporal/workflow_test.go:515: function too long, lines 71, limit 50
- tools/cockpit-temporal/workflow_test.go:213: function too long, lines 65, limit 50
- tools/cockpit-temporal/workflow_test.go:1180: function too long, lines 64, limit 50
- tools/cockpit-temporal/workflow_test.go:872: function too long, lines 61, limit 50
- tools/cockpit-temporal/workflow_test.go:936: function too long, lines 57, limit 50
- tools/cockpit-temporal/workflow_test.go:1333: function too long, lines 57, limit 50
- tools/cockpit-temporal/workflow_test.go:692: function too long, lines 55, limit 50
- tools/cockpit-temporal/workflow_test.go:421: function too long, lines 53, limit 50
- tools/cockpit-temporal/workflow_test.go:213: function too complex, complexity 18, limit 10
- tools/cockpit-temporal/workflow_test.go:318: function too complex, complexity 18, limit 10
- tools/cockpit-temporal/workflow_test.go:797: function too complex, complexity 18, limit 10
- tools/cockpit-temporal/workflow_test.go:872: function too complex, complexity 18, limit 10
- tools/cockpit-temporal/workflow_test.go:1180: function too complex, complexity 17, limit 10
- tools/cockpit-temporal/workflow_test.go:370: function too complex, complexity 15, limit 10
- tools/cockpit-temporal/workflow_test.go:515: function too complex, complexity 15, limit 10
- tools/cockpit-temporal/workflow_test.go:936: function too complex, complexity 14, limit 10
- tools/cockpit-temporal/workflow_test.go:18: function too complex, complexity 13, limit 10
- tools/cockpit-temporal/workflow_test.go:692: function too complex, complexity 13, limit 10
- tools/cockpit-temporal/workflow_test.go:589: function too complex, complexity 12, limit 10
- tools/cockpit-temporal/workflow_test.go:641: function too complex, complexity 12, limit 10
- tools/cockpit-temporal/workflow_test.go:1333: function too complex, complexity 12, limit 10
- tools/cockpit-temporal/workflow_test.go:156: function too complex, complexity 11, limit 10
- tools/cockpit-temporal/workflow_test.go:193: nesting too deep, levels 6, limit 4
- tools/cockpit-temporal/workflow_test.go:118: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:318: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:370: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:589: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:641: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:692: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:750: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:797: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:872: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:936: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:996: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:1041: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:1087: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:1180: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/workflow_test.go:1333: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
