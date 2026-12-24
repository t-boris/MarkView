---
type: feature
id: simplify-tls-go-2-problems
title: Simplify tls.go (2 problems)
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

# Simplify tls.go (2 problems)

## Idea

From the Project Audit.

- tools/cockpit-temporal/localtls/tls.go:26: function too long, lines 62, limit 50
- tools/cockpit-temporal/localtls/tls.go:26: function too complex, complexity 16, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
