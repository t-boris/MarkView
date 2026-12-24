---
type: feature
id: simplify-server-go-2-problems
title: Simplify server.go (2 problems)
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

# Simplify server.go (2 problems)

## Idea

From the Project Audit.

- tools/cockpit-temporal/localserver/server.go:44: function too long, lines 98, limit 50
- tools/cockpit-temporal/localserver/server.go:44: function too complex, complexity 25, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
