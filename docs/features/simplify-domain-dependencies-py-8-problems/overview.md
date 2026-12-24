---
type: feature
id: simplify-domain-dependencies-py-8-problems
title: Simplify domain-dependencies.py (8 problems)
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

# Simplify domain-dependencies.py (8 problems)

## Idea

From the Project Audit.

- tools/lint/domain-dependencies.py:106: function too complex, complexity 31, limit 10
- tools/lint/domain-dependencies.py:106: function too long, lines 51, limit 50
- tools/lint/domain-dependencies.py:51: function too complex, complexity 21, limit 10
- tools/lint/domain-dependencies.py:185: function too complex, complexity 12, limit 10
- tools/lint/domain-dependencies.py:248: function too complex, complexity 11, limit 10
- tools/lint/domain-dependencies.py:51: nesting too deep, levels 6, limit 4
- tools/lint/domain-dependencies.py:106: nesting too deep, levels 6, limit 4
- tools/lint/domain-dependencies.py:185: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
