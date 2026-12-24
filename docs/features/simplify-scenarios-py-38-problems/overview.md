---
type: feature
id: simplify-scenarios-py-38-problems
title: Simplify scenarios.py (38 problems)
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

# Simplify scenarios.py (38 problems)

## Idea

From the Project Audit.

- tools/tests/cockpit-e2e/scenarios.py:668: function too complex, complexity 73, limit 10
- tools/tests/cockpit-e2e/scenarios.py:455: function too complex, complexity 31, limit 10
- tools/tests/cockpit-e2e/scenarios.py:372: function too complex, complexity 29, limit 10
- tools/tests/cockpit-e2e/scenarios.py:725: function too complex, complexity 27, limit 10
- tools/tests/cockpit-e2e/scenarios.py:199: nesting too deep, levels 20, limit 4
- tools/tests/cockpit-e2e/scenarios.py:274: nesting too deep, levels 20, limit 4
- tools/tests/cockpit-e2e/scenarios.py:658: nesting too deep, levels 16, limit 4
- tools/tests/cockpit-e2e/scenarios.py:446: nesting too deep, levels 14, limit 4
- tools/tests/cockpit-e2e/scenarios.py:668: nesting too deep, levels 13, limit 4
- tools/tests/cockpit-e2e/scenarios.py:773: nesting too deep, levels 13, limit 4
- tools/tests/cockpit-e2e/scenarios.py:35: nesting too deep, levels 11, limit 4
- tools/tests/cockpit-e2e/scenarios.py:60: nesting too deep, levels 11, limit 4
- tools/tests/cockpit-e2e/scenarios.py:70: nesting too deep, levels 11, limit 4
- tools/tests/cockpit-e2e/scenarios.py:414: nesting too deep, levels 10, limit 4
- tools/tests/cockpit-e2e/scenarios.py:129: nesting too deep, levels 8, limit 4
- tools/tests/cockpit-e2e/scenarios.py:619: nesting too deep, levels 8, limit 4
- tools/tests/cockpit-e2e/scenarios.py:30: nesting too deep, levels 7, limit 4
- tools/tests/cockpit-e2e/scenarios.py: file too large, lines 868, limit 500
- tools/tests/cockpit-e2e/scenarios.py:668: function too long, lines 55, limit 50
- tools/tests/cockpit-e2e/scenarios.py:274: function too complex, complexity 24, limit 10
- tools/tests/cockpit-e2e/scenarios.py:600: function too complex, complexity 23, limit 10
- tools/tests/cockpit-e2e/scenarios.py:129: function too complex, complexity 22, limit 10
- tools/tests/cockpit-e2e/scenarios.py:780: function too complex, complexity 20, limit 10
- tools/tests/cockpit-e2e/scenarios.py:199: function too complex, complexity 18, limit 10
- tools/tests/cockpit-e2e/scenarios.py:499: function too complex, complexity 18, limit 10
- tools/tests/cockpit-e2e/scenarios.py:751: function too complex, complexity 18, limit 10
- tools/tests/cockpit-e2e/scenarios.py:522: function too complex, complexity 17, limit 10
- tools/tests/cockpit-e2e/scenarios.py:577: function too complex, complexity 15, limit 10
- tools/tests/cockpit-e2e/scenarios.py:552: function too complex, complexity 14, limit 10
- tools/tests/cockpit-e2e/scenarios.py:568: function too complex, complexity 14, limit 10
- tools/tests/cockpit-e2e/scenarios.py:307: function too complex, complexity 13, limit 10
- tools/tests/cockpit-e2e/scenarios.py:231: function too complex, complexity 11, limit 10
- tools/tests/cockpit-e2e/scenarios.py:250: function too complex, complexity 11, limit 10
- tools/tests/cockpit-e2e/scenarios.py:173: too many parameters, parameters 7, limit 5
- tools/tests/cockpit-e2e/scenarios.py:332: nesting too deep, levels 6, limit 4
- tools/tests/cockpit-e2e/scenarios.py:173: nesting too deep, levels 5, limit 4
- tools/tests/cockpit-e2e/scenarios.py:522: nesting too deep, levels 5, limit 4
- tools/tests/cockpit-e2e/scenarios.py:552: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
