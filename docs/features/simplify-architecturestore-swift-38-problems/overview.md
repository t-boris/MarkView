---
type: feature
id: simplify-architecturestore-swift-38-problems
title: Simplify ArchitectureStore.swift (38 problems)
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

# Simplify ArchitectureStore.swift (38 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/ArchitectureStore.swift: file too large, lines 1999, limit 500
- MarkView/Models/Architecture/ArchitectureStore.swift:11: type too large, lines 1589, limit 300
- MarkView/Models/Architecture/ArchitectureStore.swift: complex file that changes often, 31 changes in 12 months, complexity 384
- MarkView/Models/Architecture/ArchitectureStore.swift:1850: function too long, lines 96, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:522: function too long, lines 94, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:908: function too long, lines 81, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:784: function too long, lines 75, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:238: function too long, lines 66, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:1241: function too long, lines 64, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:1489: function too long, lines 63, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:389: function too long, lines 54, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:1659: function too long, lines 54, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:1122: function too long, lines 52, limit 50
- MarkView/Models/Architecture/ArchitectureStore.swift:1850: function too complex, complexity 25, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:1241: function too complex, complexity 22, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:1122: function too complex, complexity 16, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:1005: function too complex, complexity 15, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:1764: function too complex, complexity 14, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:1489: function too complex, complexity 13, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:238: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:389: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:522: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:641: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:908: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:1374: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:1418: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:1574: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureStore.swift:641: too many parameters, parameters 8, limit 5
- MarkView/Models/Architecture/ArchitectureStore.swift:1489: too many parameters, parameters 8, limit 5
- MarkView/Models/Architecture/ArchitectureStore.swift:774: too many parameters, parameters 7, limit 5
- MarkView/Models/Architecture/ArchitectureStore.swift:389: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/ArchitectureStore.swift:1059: too many parameters, parameters 6, limit 5
- MarkView/Models/Architecture/ArchitectureStore.swift:1489: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/ArchitectureStore.swift:1810: too many parameters, parameters 6, limit 5
- MarkView/Models/Architecture/ArchitectureStore.swift:784: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/ArchitectureStore.swift:908: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/ArchitectureStore.swift:1659: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/ArchitectureStore.swift:1850: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
