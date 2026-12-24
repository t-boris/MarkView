---
type: feature
id: simplify-workspacestatehosttests-swift-40-problems
title: Simplify WorkspaceStateHostTests.swift (40 problems)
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

# Simplify WorkspaceStateHostTests.swift (40 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/WorkspaceStateHostTests.swift: file too large, lines 2780, limit 500
- MarkViewHostedTests/WorkspaceStateHostTests.swift:667: function too long, lines 217, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1656: function too long, lines 182, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:930: function too long, lines 176, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:13: function too long, lines 161, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:207: function too long, lines 140, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1218: function too long, lines 124, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2435: function too long, lines 124, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1370: function too long, lines 111, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2017: function too complex, complexity 49, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1656: function too complex, complexity 44, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:13: function too complex, complexity 43, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:667: function too complex, complexity 41, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:930: function too complex, complexity 40, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:458: function too complex, complexity 29, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:573: function too complex, complexity 27, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1218: function too complex, complexity 27, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1509: function too complex, complexity 27, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1860: function too long, lines 97, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2661: function too long, lines 97, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:458: function too long, lines 95, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:573: function too long, lines 86, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2017: function too long, lines 86, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1509: function too long, lines 81, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1137: function too long, lines 76, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2351: function too long, lines 70, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2279: function too long, lines 68, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:377: function too long, lines 66, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2202: function too long, lines 64, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2591: function too long, lines 61, limit 50
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1860: function too complex, complexity 25, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1370: function too complex, complexity 22, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2279: function too complex, complexity 21, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2435: function too complex, complexity 18, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:207: function too complex, complexity 17, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1606: function too complex, complexity 17, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:2591: function too complex, complexity 17, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:377: function too complex, complexity 15, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:1137: function too complex, complexity 11, limit 10
- MarkViewHostedTests/WorkspaceStateHostTests.swift:667: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
