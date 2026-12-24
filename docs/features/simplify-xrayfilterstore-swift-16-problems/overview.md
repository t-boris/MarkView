---
type: feature
id: simplify-xrayfilterstore-swift-16-problems
title: Simplify XRayFilterStore.swift (16 problems)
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

# Simplify XRayFilterStore.swift (16 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/XRayFilterStore.swift:12: type too large, lines 660, limit 300
- MarkView/Models/Architecture/XRayFilterStore.swift:269: function too long, lines 155, limit 50
- MarkView/Models/Architecture/XRayFilterStore.swift:269: function too complex, complexity 42, limit 10
- MarkView/Models/Architecture/XRayFilterStore.swift:64: function too complex, complexity 32, limit 10
- MarkView/Models/Architecture/XRayFilterStore.swift: file too large, lines 777, limit 500
- MarkView/Models/Architecture/XRayFilterStore.swift:64: function too long, lines 86, limit 50
- MarkView/Models/Architecture/XRayFilterStore.swift:490: function too long, lines 78, limit 50
- MarkView/Models/Architecture/XRayFilterStore.swift:160: function too long, lines 77, limit 50
- MarkView/Models/Architecture/XRayFilterStore.swift:160: function too complex, complexity 20, limit 10
- MarkView/Models/Architecture/XRayFilterStore.swift:490: function too complex, complexity 19, limit 10
- MarkView/Models/Architecture/XRayFilterStore.swift:745: function too complex, complexity 13, limit 10
- MarkView/Models/Architecture/XRayFilterStore.swift:269: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/XRayFilterStore.swift:64: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/XRayFilterStore.swift:160: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/XRayFilterStore.swift:490: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/XRayFilterStore.swift:745: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
