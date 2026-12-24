---
type: feature
id: simplify-changediff-swift-7-problems
title: Simplify ChangeDiff.swift (7 problems)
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

# Simplify ChangeDiff.swift (7 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/ChangeDiff.swift:6: type too large, lines 312, limit 300
- MarkView/Models/Architecture/ChangeDiff.swift:291: function too long, lines 58, limit 50
- MarkView/Models/Architecture/ChangeDiff.swift:28: function too complex, complexity 22, limit 10
- MarkView/Models/Architecture/ChangeDiff.swift:137: function too complex, complexity 17, limit 10
- MarkView/Models/Architecture/ChangeDiff.swift:82: function too complex, complexity 14, limit 10
- MarkView/Models/Architecture/ChangeDiff.swift:291: function too complex, complexity 14, limit 10
- MarkView/Models/Architecture/ChangeDiff.swift:28: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
