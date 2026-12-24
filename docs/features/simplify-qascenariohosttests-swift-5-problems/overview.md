---
type: feature
id: simplify-qascenariohosttests-swift-5-problems
title: Simplify QAScenarioHostTests.swift (5 problems)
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

# Simplify QAScenarioHostTests.swift (5 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/QAScenarioHostTests.swift: file too large, lines 1720, limit 500
- MarkViewHostedTests/QAScenarioHostTests.swift:6: type too large, lines 1499, limit 300
- MarkViewHostedTests/QAScenarioHostTests.swift:7: function too long, lines 1497, limit 50
- MarkViewHostedTests/QAScenarioHostTests.swift:7: function too complex, complexity 608, limit 10
- MarkViewHostedTests/QAScenarioHostTests.swift:7: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
