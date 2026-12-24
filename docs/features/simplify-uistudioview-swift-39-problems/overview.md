---
type: feature
id: simplify-uistudioview-swift-39-problems
title: Simplify UIStudioView.swift (39 problems)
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

# Simplify UIStudioView.swift (39 problems)

## Idea

From the Project Audit.

- MarkView/Views/UIStudio/UIStudioView.swift: file too large, lines 1984, limit 500
- MarkView/Views/UIStudio/UIStudioView.swift:11: type too large, lines 678, limit 300
- MarkView/Views/UIStudio/UIStudioView.swift:1347: function too long, lines 117, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:862: function too complex, complexity 28, limit 10
- MarkView/Views/UIStudio/UIStudioView.swift:1347: nesting too deep, levels 8, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1690: nesting too deep, levels 8, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:42: nesting too deep, levels 7, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:862: nesting too deep, levels 7, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1878: nesting too deep, levels 7, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:862: function too long, lines 93, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:283: function too long, lines 89, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:1690: function too long, lines 78, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:1575: function too long, lines 75, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:97: function too long, lines 66, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:1014: function too long, lines 61, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:1131: function too long, lines 61, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:1878: function too long, lines 60, limit 50
- MarkView/Views/UIStudio/UIStudioView.swift:283: function too complex, complexity 15, limit 10
- MarkView/Views/UIStudio/UIStudioView.swift:1690: function too complex, complexity 14, limit 10
- MarkView/Views/UIStudio/UIStudioView.swift:1347: function too complex, complexity 12, limit 10
- MarkView/Views/UIStudio/UIStudioView.swift:1575: function too complex, complexity 12, limit 10
- MarkView/Views/UIStudio/UIStudioView.swift:97: function too complex, complexity 11, limit 10
- MarkView/Views/UIStudio/UIStudioView.swift:1496: function too complex, complexity 11, limit 10
- MarkView/Views/UIStudio/UIStudioView.swift:97: nesting too deep, levels 6, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:185: nesting too deep, levels 6, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:420: nesting too deep, levels 6, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:498: nesting too deep, levels 6, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:678: nesting too deep, levels 6, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1014: nesting too deep, levels 6, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1194: nesting too deep, levels 6, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:454: nesting too deep, levels 5, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:537: nesting too deep, levels 5, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:622: nesting too deep, levels 5, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:807: nesting too deep, levels 5, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1084: nesting too deep, levels 5, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1131: nesting too deep, levels 5, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1496: nesting too deep, levels 5, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1575: nesting too deep, levels 5, limit 4
- MarkView/Views/UIStudio/UIStudioView.swift:1772: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
