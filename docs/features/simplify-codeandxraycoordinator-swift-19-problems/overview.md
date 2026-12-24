---
type: feature
id: simplify-codeandxraycoordinator-swift-19-problems
title: Simplify CodeAndXRayCoordinator.swift (19 problems)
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

# Simplify CodeAndXRayCoordinator.swift (19 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:46: type too large, lines 670, limit 300
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:502: function too long, lines 203, limit 50
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:502: function too complex, complexity 88, limit 10
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift: file too large, lines 845, limit 500
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:121: function too long, lines 70, limit 50
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:323: function too long, lines 51, limit 50
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift: complex file that changes often, 21 changes in 12 months, complexity 278
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:290: function too complex, complexity 17, limit 10
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:323: function too complex, complexity 17, limit 10
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:121: function too complex, complexity 15, limit 10
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:717: function too complex, complexity 13, limit 10
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:817: function too complex, complexity 13, limit 10
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:738: function too complex, complexity 12, limit 10
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:121: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:323: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:502: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:738: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:798: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:817: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
