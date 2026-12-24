---
type: feature
id: simplify-projectoperationsstore-swift-11-problems
title: Simplify ProjectOperationsStore.swift (11 problems)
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

# Simplify ProjectOperationsStore.swift (11 problems)

## Idea

From the Project Audit.

- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:368: nesting too deep, levels 7, limit 4
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift: file too large, lines 722, limit 500
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:96: type too large, lines 526, limit 300
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:260: function too complex, complexity 15, limit 10
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:557: function too complex, complexity 15, limit 10
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift: complex file that changes often, 12 changes in 12 months, complexity 184
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:505: function too complex, complexity 11, limit 10
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:260: nesting too deep, levels 5, limit 4
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:345: nesting too deep, levels 5, limit 4
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:557: nesting too deep, levels 5, limit 4
- MarkView/Models/ProjectOps/ProjectOperationsStore.swift:699: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
