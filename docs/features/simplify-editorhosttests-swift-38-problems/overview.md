---
type: feature
id: simplify-editorhosttests-swift-38-problems
title: Simplify EditorHostTests.swift (38 problems)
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

# Simplify EditorHostTests.swift (38 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/EditorHostTests.swift: file too large, lines 3279, limit 500
- MarkViewHostedTests/EditorHostTests.swift:1431: function too long, lines 318, limit 50
- MarkViewHostedTests/EditorHostTests.swift:944: function too long, lines 188, limit 50
- MarkViewHostedTests/EditorHostTests.swift:2424: function too long, lines 169, limit 50
- MarkViewHostedTests/EditorHostTests.swift:2053: function too long, lines 149, limit 50
- MarkViewHostedTests/EditorHostTests.swift:1250: function too long, lines 148, limit 50
- MarkViewHostedTests/EditorHostTests.swift:2243: function too long, lines 140, limit 50
- MarkViewHostedTests/EditorHostTests.swift:784: function too long, lines 116, limit 50
- MarkViewHostedTests/EditorHostTests.swift:1431: function too complex, complexity 115, limit 10
- MarkViewHostedTests/EditorHostTests.swift:2962: function too long, lines 111, limit 50
- MarkViewHostedTests/EditorHostTests.swift:2630: function too long, lines 104, limit 50
- MarkViewHostedTests/EditorHostTests.swift:2760: function too long, lines 101, limit 50
- MarkViewHostedTests/EditorHostTests.swift:2962: function too complex, complexity 58, limit 10
- MarkViewHostedTests/EditorHostTests.swift:1250: function too complex, complexity 57, limit 10
- MarkViewHostedTests/EditorHostTests.swift:2630: function too complex, complexity 43, limit 10
- MarkViewHostedTests/EditorHostTests.swift:944: function too complex, complexity 39, limit 10
- MarkViewHostedTests/EditorHostTests.swift:2891: function too complex, complexity 35, limit 10
- MarkViewHostedTests/EditorHostTests.swift:2424: function too complex, complexity 30, limit 10
- MarkViewHostedTests/EditorHostTests.swift:88: type too large, lines 582, limit 300
- MarkViewHostedTests/EditorHostTests.swift:1849: function too long, lines 90, limit 50
- MarkViewHostedTests/EditorHostTests.swift:1153: function too long, lines 85, limit 50
- MarkViewHostedTests/EditorHostTests.swift:1959: function too long, lines 78, limit 50
- MarkViewHostedTests/EditorHostTests.swift:721: function too long, lines 62, limit 50
- MarkViewHostedTests/EditorHostTests.swift:2891: function too long, lines 62, limit 50
- MarkViewHostedTests/EditorHostTests.swift:250: function too long, lines 55, limit 50
- MarkViewHostedTests/EditorHostTests.swift:623: function too long, lines 53, limit 50
- MarkViewHostedTests/EditorHostTests.swift:784: function too complex, complexity 24, limit 10
- MarkViewHostedTests/EditorHostTests.swift:1849: function too complex, complexity 22, limit 10
- MarkViewHostedTests/EditorHostTests.swift:2243: function too complex, complexity 19, limit 10
- MarkViewHostedTests/EditorHostTests.swift:1959: function too complex, complexity 16, limit 10
- MarkViewHostedTests/EditorHostTests.swift:1791: function too complex, complexity 15, limit 10
- MarkViewHostedTests/EditorHostTests.swift:721: function too complex, complexity 13, limit 10
- MarkViewHostedTests/EditorHostTests.swift:904: function too complex, complexity 12, limit 10
- MarkViewHostedTests/EditorHostTests.swift:623: function too complex, complexity 11, limit 10
- MarkViewHostedTests/EditorHostTests.swift:721: nesting too deep, levels 5, limit 4
- MarkViewHostedTests/EditorHostTests.swift:784: nesting too deep, levels 5, limit 4
- MarkViewHostedTests/EditorHostTests.swift:944: nesting too deep, levels 5, limit 4
- MarkViewHostedTests/EditorHostTests.swift:1250: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
