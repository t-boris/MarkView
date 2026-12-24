---
type: feature
id: simplify-processgraphstore-swift-8-problems
title: Simplify ProcessGraphStore.swift (8 problems)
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

# Simplify ProcessGraphStore.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/ProcessGraphStore.swift:5: type too large, lines 343, limit 300
- MarkView/Models/Architecture/ProcessGraphStore.swift:65: function too long, lines 65, limit 50
- MarkView/Models/Architecture/ProcessGraphStore.swift:65: function too complex, complexity 21, limit 10
- MarkView/Models/Architecture/ProcessGraphStore.swift:185: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ProcessGraphStore.swift:155: too many parameters, parameters 7, limit 5
- MarkView/Models/Architecture/ProcessGraphStore.swift:324: too many parameters, parameters 6, limit 5
- MarkView/Models/Architecture/ProcessGraphStore.swift:65: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/ProcessGraphStore.swift:324: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
