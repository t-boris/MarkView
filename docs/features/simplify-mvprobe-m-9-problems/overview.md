---
type: feature
id: simplify-mvprobe-m-9-problems
title: Simplify mvprobe.m (9 problems)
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

# Simplify mvprobe.m (9 problems)

## Idea

From the Project Audit.

- tools/tests/app-probe/mvprobe.m:260: function too long, lines 194, limit 50
- tools/tests/app-probe/mvprobe.m:260: function too complex, complexity 88, limit 10
- tools/tests/app-probe/mvprobe.m: file too large, lines 504, limit 500
- tools/tests/app-probe/mvprobe.m:55: function too complex, complexity 21, limit 10
- tools/tests/app-probe/mvprobe.m:172: function too complex, complexity 18, limit 10
- tools/tests/app-probe/mvprobe.m:128: function too complex, complexity 16, limit 10
- tools/tests/app-probe/mvprobe.m:40: too many parameters, parameters 7, limit 5
- tools/tests/app-probe/mvprobe.m:128: too many parameters, parameters 7, limit 5
- tools/tests/app-probe/mvprobe.m:34: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
