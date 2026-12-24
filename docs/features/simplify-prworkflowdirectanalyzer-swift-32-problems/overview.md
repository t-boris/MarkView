---
type: feature
id: simplify-prworkflowdirectanalyzer-swift-32-problems
title: Simplify PRWorkflowDirectAnalyzer.swift (32 problems)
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

# Simplify PRWorkflowDirectAnalyzer.swift (32 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift: file too large, lines 1716, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:963: type too large, lines 690, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1049: function too long, lines 198, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1391: function too long, lines 159, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:586: function too long, lines 142, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:156: function too long, lines 141, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:831: function too long, lines 108, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:831: function too complex, complexity 51, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:156: function too complex, complexity 37, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1049: function too complex, complexity 36, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:586: function too complex, complexity 26, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:7: type too large, lines 459, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:519: type too large, lines 377, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1593: function too long, lines 84, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:447: function too long, lines 66, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1301: function too long, lines 63, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:447: function too complex, complexity 19, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1391: function too complex, complexity 16, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1301: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1593: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:365: function too complex, complexity 11, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1391: too many parameters, parameters 8, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:973: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:586: too many parameters, parameters 6, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1000: too many parameters, parameters 6, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1049: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1370: too many parameters, parameters 6, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1575: too many parameters, parameters 6, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:156: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:447: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:586: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/PRWorkflowDirectAnalyzer.swift:1593: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
