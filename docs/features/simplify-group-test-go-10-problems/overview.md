---
type: feature
id: simplify-group-test-go-10-problems
title: Simplify group_test.go (10 problems)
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

# Simplify group_test.go (10 problems)

## Idea

From the Project Audit.

- tools/cockpit-temporal/group_test.go:82: function too long, lines 51, limit 50
- tools/cockpit-temporal/group_test.go:136: function too complex, complexity 18, limit 10
- tools/cockpit-temporal/group_test.go:82: function too complex, complexity 17, limit 10
- tools/cockpit-temporal/group_test.go:195: function too complex, complexity 14, limit 10
- tools/cockpit-temporal/group_test.go:236: function too complex, complexity 12, limit 10
- tools/cockpit-temporal/group_test.go:293: function too complex, complexity 11, limit 10
- tools/cockpit-temporal/group_test.go:82: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/group_test.go:195: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/group_test.go:236: nesting too deep, levels 5, limit 4
- tools/cockpit-temporal/group_test.go:326: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
