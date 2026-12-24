---
type: feature
id: simplify-memory-store-mjs-5-problems
title: Simplify memory-store.mjs (5 problems)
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

# Simplify memory-store.mjs (5 problems)

## Idea

From the Project Audit.

- tools/remote-relay/memory-store.mjs:34: function too complex, complexity 15, limit 10
- tools/remote-relay/memory-store.mjs:51: function too complex, complexity 15, limit 10
- tools/remote-relay/memory-store.mjs:104: function too complex, complexity 11, limit 10
- tools/remote-relay/memory-store.mjs:71: too many parameters, parameters 7, limit 5
- tools/remote-relay/memory-store.mjs:51: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
