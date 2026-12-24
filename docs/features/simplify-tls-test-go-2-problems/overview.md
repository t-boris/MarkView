---
type: feature
id: simplify-tls-test-go-2-problems
title: Simplify tls_test.go (2 problems)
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

# Simplify tls_test.go (2 problems)

## Idea

From the Project Audit.

- tools/cockpit-temporal/localtls/tls_test.go:41: function too long, lines 63, limit 50
- tools/cockpit-temporal/localtls/tls_test.go:41: function too complex, complexity 13, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
