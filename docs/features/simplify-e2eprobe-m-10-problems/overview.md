---
type: feature
id: simplify-e2eprobe-m-10-problems
title: Simplify e2eprobe.m (10 problems)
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

# Simplify e2eprobe.m (10 problems)

## Idea

From the Project Audit.

- tools/tests/cockpit-e2e/e2eprobe.m:271: function too long, lines 236, limit 50
- tools/tests/cockpit-e2e/e2eprobe.m:271: function too complex, complexity 99, limit 10
- tools/tests/cockpit-e2e/e2eprobe.m: file too large, lines 558, limit 500
- tools/tests/cockpit-e2e/e2eprobe.m:45: function too complex, complexity 21, limit 10
- tools/tests/cockpit-e2e/e2eprobe.m:211: function too complex, complexity 13, limit 10
- tools/tests/cockpit-e2e/e2eprobe.m:118: function too complex, complexity 12, limit 10
- tools/tests/cockpit-e2e/e2eprobe.m:160: function too complex, complexity 12, limit 10
- tools/tests/cockpit-e2e/e2eprobe.m:37: too many parameters, parameters 7, limit 5
- tools/tests/cockpit-e2e/e2eprobe.m:31: too many parameters, parameters 6, limit 5
- tools/tests/cockpit-e2e/e2eprobe.m:118: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
