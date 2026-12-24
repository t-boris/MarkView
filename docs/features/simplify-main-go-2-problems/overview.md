---
type: feature
id: simplify-main-go-2-problems
title: Simplify main.go (2 problems)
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

# Simplify main.go (2 problems)

## Idea

From the Project Audit.

- tools/cockpit-temporal/cmd/control/main.go:30: function too complex, complexity 22, limit 10
- tools/cockpit-temporal/cmd/control/main.go:62: function too complex, complexity 12, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
