---
type: feature
id: simplify-contentview-swift-21-problems
title: Simplify ContentView.swift (21 problems)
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

# Simplify ContentView.swift (21 problems)

## Idea

From the Project Audit.

- MarkView/Views/Workspace/ContentView.swift: file too large, lines 1451, limit 500
- MarkView/Views/Workspace/ContentView.swift:218: type too large, lines 718, limit 300
- MarkView/Views/Workspace/ContentView.swift:269: function too long, lines 205, limit 50
- MarkView/Views/Workspace/ContentView.swift: complex file that changes often, 44 changes in 12 months, complexity 269
- MarkView/Views/Workspace/ContentView.swift:269: function too complex, complexity 43, limit 10
- MarkView/Views/Workspace/ContentView.swift:269: nesting too deep, levels 8, limit 4
- MarkView/Views/Workspace/ContentView.swift:907: nesting too deep, levels 7, limit 4
- MarkView/Views/Workspace/ContentView.swift:1176: nesting too deep, levels 7, limit 4
- MarkView/Views/Workspace/ContentView.swift:485: function too long, lines 83, limit 50
- MarkView/Views/Workspace/ContentView.swift:1281: function too long, lines 77, limit 50
- MarkView/Views/Workspace/ContentView.swift:1060: function too long, lines 74, limit 50
- MarkView/Views/Workspace/ContentView.swift:734: function too long, lines 62, limit 50
- MarkView/Views/Workspace/ContentView.swift:1281: function too complex, complexity 24, limit 10
- MarkView/Views/Workspace/ContentView.swift:734: function too complex, complexity 16, limit 10
- MarkView/Views/Workspace/ContentView.swift:941: function too complex, complexity 16, limit 10
- MarkView/Views/Workspace/ContentView.swift:485: nesting too deep, levels 6, limit 4
- MarkView/Views/Workspace/ContentView.swift:592: too many parameters, parameters 6, limit 5
- MarkView/Views/Workspace/ContentView.swift:685: nesting too deep, levels 6, limit 4
- MarkView/Views/Workspace/ContentView.swift:1281: nesting too deep, levels 6, limit 4
- MarkView/Views/Workspace/ContentView.swift:734: nesting too deep, levels 5, limit 4
- MarkView/Views/Workspace/ContentView.swift:1000: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
