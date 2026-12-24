---
type: feature
id: simplify-uistudiosession-swift-14-problems
title: Simplify UIStudioSession.swift (14 problems)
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

# Simplify UIStudioSession.swift (14 problems)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioSession.swift: file too large, lines 2000, limit 500
- MarkView/Models/UIStudio/UIStudioSession.swift:30: type too large, lines 1360, limit 300
- MarkView/Models/UIStudio/UIStudioSession.swift:469: function too long, lines 100, limit 50
- MarkView/Models/UIStudio/UIStudioSession.swift:578: function too long, lines 54, limit 50
- MarkView/Models/UIStudio/UIStudioSession.swift:469: function too complex, complexity 25, limit 10
- MarkView/Models/UIStudio/UIStudioSession.swift: complex file that changes often, 20 changes in 12 months, complexity 461
- MarkView/Models/UIStudio/UIStudioSession.swift:1362: function too complex, complexity 18, limit 10
- MarkView/Models/UIStudio/UIStudioSession.swift:999: function too complex, complexity 15, limit 10
- MarkView/Models/UIStudio/UIStudioSession.swift:944: function too complex, complexity 14, limit 10
- MarkView/Models/UIStudio/UIStudioSession.swift:1772: function too complex, complexity 14, limit 10
- MarkView/Models/UIStudio/UIStudioSession.swift:1108: function too complex, complexity 12, limit 10
- MarkView/Models/UIStudio/UIStudioSession.swift:1473: function too complex, complexity 12, limit 10
- MarkView/Models/UIStudio/UIStudioSession.swift:399: nesting too deep, levels 5, limit 4
- MarkView/Models/UIStudio/UIStudioSession.swift:578: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
