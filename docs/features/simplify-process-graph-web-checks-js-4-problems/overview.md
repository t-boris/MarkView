---
type: feature
id: simplify-process-graph-web-checks-js-4-problems
title: Simplify process-graph-web-checks.js (4 problems)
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

# Simplify process-graph-web-checks.js (4 problems)

## Idea

From the Project Audit.

- tools/tests/process-graph-web-checks.js:29: function too long, lines 116, limit 50
- tools/tests/process-graph-web-checks.js:29: function too complex, complexity 17, limit 10
- tools/tests/process-graph-web-checks.js:2: nesting too deep, levels 5, limit 4
- tools/tests/process-graph-web-checks.js:29: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
