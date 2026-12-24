---
type: feature
id: simplify-integration-test-go-3-problems
title: Simplify integration_test.go (3 problems)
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

# Simplify integration_test.go (3 problems)

## Idea

From the Project Audit.

- tools/cockpit-temporal/localserver/integration_test.go:46: nesting too deep, levels 7, limit 4
- tools/cockpit-temporal/localserver/integration_test.go:46: function too long, lines 84, limit 50
- tools/cockpit-temporal/localserver/integration_test.go:46: function too complex, complexity 20, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
