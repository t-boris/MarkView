---
type: feature
id: simplify-xraycontent-swift-4-problems
title: Simplify XRayContent.swift (4 problems)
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

# Simplify XRayContent.swift (4 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/XRayContent.swift:14: type too large, lines 350, limit 300
- MarkView/Models/Architecture/XRayContent.swift:375: function too complex, complexity 13, limit 10
- MarkView/Models/Architecture/XRayContent.swift:158: function too complex, complexity 12, limit 10
- MarkView/Models/Architecture/XRayContent.swift:332: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
