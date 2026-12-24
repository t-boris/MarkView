---
type: feature
id: simplify-fake-claude-py-8-problems
title: Simplify fake-claude.py (8 problems)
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

# Simplify fake-claude.py (8 problems)

## Idea

From the Project Audit.

- tools/tests/cockpit-e2e/fake-claude.py:183: function too complex, complexity 34, limit 10
- tools/tests/cockpit-e2e/fake-claude.py:49: nesting too deep, levels 9, limit 4
- tools/tests/cockpit-e2e/fake-claude.py:84: nesting too deep, levels 9, limit 4
- tools/tests/cockpit-e2e/fake-claude.py:125: nesting too deep, levels 9, limit 4
- tools/tests/cockpit-e2e/fake-claude.py:183: nesting too deep, levels 7, limit 4
- tools/tests/cockpit-e2e/fake-claude.py:183: function too long, lines 90, limit 50
- tools/tests/cockpit-e2e/fake-claude.py:49: function too complex, complexity 13, limit 10
- tools/tests/cockpit-e2e/fake-claude.py:84: function too complex, complexity 13, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
