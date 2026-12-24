---
type: feature
id: simplify-cycletimeviews-swift-14-problems
title: Simplify CycleTimeViews.swift (14 problems)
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

# Simplify CycleTimeViews.swift (14 problems)

## Idea

From the Project Audit.

- MarkView/Views/Lifecycle/CycleTimeViews.swift:454: nesting too deep, levels 8, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:284: nesting too deep, levels 7, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:312: nesting too deep, levels 7, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:366: nesting too deep, levels 7, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:636: nesting too deep, levels 7, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift: file too large, lines 730, limit 500
- MarkView/Views/Lifecycle/CycleTimeViews.swift:454: function too long, lines 55, limit 50
- MarkView/Views/Lifecycle/CycleTimeViews.swift:569: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:682: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:65: nesting too deep, levels 5, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:340: nesting too deep, levels 5, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:402: nesting too deep, levels 5, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:540: nesting too deep, levels 5, limit 4
- MarkView/Views/Lifecycle/CycleTimeViews.swift:605: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
