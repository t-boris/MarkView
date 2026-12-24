---
type: feature
id: simplify-redis-http-mjs-2-problems
title: Simplify redis-http.mjs (2 problems)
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

# Simplify redis-http.mjs (2 problems)

## Idea

From the Project Audit.

- tools/remote-relay/redis-http.mjs:23: function too complex, complexity 16, limit 10
- tools/remote-relay/redis-http.mjs:23: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
