---
type: feature
id: simplify-bookbuilder-swift-10-problems
title: Simplify BookBuilder.swift (10 problems)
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

# Simplify BookBuilder.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/BookBuilder.swift:441: function too complex, complexity 30, limit 10
- MarkView/Models/Architecture/BookBuilder.swift: file too large, lines 703, limit 500
- MarkView/Models/Architecture/BookBuilder.swift:10: type too large, lines 563, limit 300
- MarkView/Models/Architecture/BookBuilder.swift:620: function too long, lines 78, limit 50
- MarkView/Models/Architecture/BookBuilder.swift:441: function too long, lines 64, limit 50
- MarkView/Models/Architecture/BookBuilder.swift:269: function too long, lines 53, limit 50
- MarkView/Models/Architecture/BookBuilder.swift:353: function too complex, complexity 22, limit 10
- MarkView/Models/Architecture/BookBuilder.swift:620: function too complex, complexity 18, limit 10
- MarkView/Models/Architecture/BookBuilder.swift:70: function too complex, complexity 15, limit 10
- MarkView/Models/Architecture/BookBuilder.swift:441: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
