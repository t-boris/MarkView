---
type: feature
id: simplify-e2e-py-4-problems
title: Simplify e2e.py (4 problems)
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

# Simplify e2e.py (4 problems)

## Idea

From the Project Audit.

- tools/tests/cockpit-e2e/e2e.py:136: nesting too deep, levels 14, limit 4
- tools/tests/cockpit-e2e/e2e.py:104: nesting too deep, levels 7, limit 4
- tools/tests/cockpit-e2e/e2e.py:136: function too long, lines 62, limit 50
- tools/tests/cockpit-e2e/e2e.py:136: function too complex, complexity 20, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
