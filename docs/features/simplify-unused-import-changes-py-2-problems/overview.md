---
type: feature
id: simplify-unused-import-changes-py-2-problems
title: Simplify unused-import-changes.py (2 problems)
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

# Simplify unused-import-changes.py (2 problems)

## Idea

From the Project Audit.

- tools/ci/unused-import-changes.py:17: nesting too deep, levels 9, limit 4
- tools/ci/unused-import-changes.py:17: function too complex, complexity 20, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
