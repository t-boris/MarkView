---
type: feature
id: simplify-changereviewstore-swift-18-problems
title: Simplify ChangeReviewStore.swift (18 problems)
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

# Simplify ChangeReviewStore.swift (18 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/ChangeReviewStore.swift: file too large, lines 1039, limit 500
- MarkView/Models/Architecture/ChangeReviewStore.swift:13: type too large, lines 883, limit 300
- MarkView/Models/Architecture/ChangeReviewStore.swift:580: function too long, lines 112, limit 50
- MarkView/Models/Architecture/ChangeReviewStore.swift:700: function too long, lines 106, limit 50
- MarkView/Models/Architecture/ChangeReviewStore.swift:436: function too long, lines 80, limit 50
- MarkView/Models/Architecture/ChangeReviewStore.swift:233: function too long, lines 74, limit 50
- MarkView/Models/Architecture/ChangeReviewStore.swift:520: function too long, lines 52, limit 50
- MarkView/Models/Architecture/ChangeReviewStore.swift:233: function too complex, complexity 20, limit 10
- MarkView/Models/Architecture/ChangeReviewStore.swift:580: function too complex, complexity 17, limit 10
- MarkView/Models/Architecture/ChangeReviewStore.swift:700: function too complex, complexity 17, limit 10
- MarkView/Models/Architecture/ChangeReviewStore.swift:436: function too complex, complexity 16, limit 10
- MarkView/Models/Architecture/ChangeReviewStore.swift:520: function too complex, complexity 13, limit 10
- MarkView/Models/Architecture/ChangeReviewStore.swift:520: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/ChangeReviewStore.swift:700: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/ChangeReviewStore.swift:935: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/ChangeReviewStore.swift:412: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/ChangeReviewStore.swift:436: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/ChangeReviewStore.swift:580: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
