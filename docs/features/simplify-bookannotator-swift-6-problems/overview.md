---
type: feature
id: simplify-bookannotator-swift-6-problems
title: Simplify BookAnnotator.swift (6 problems)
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

# Simplify BookAnnotator.swift (6 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/BookAnnotator.swift:332: function too complex, complexity 35, limit 10
- MarkView/Models/Architecture/BookAnnotator.swift: file too large, lines 512, limit 500
- MarkView/Models/Architecture/BookAnnotator.swift:11: type too large, lines 432, limit 300
- MarkView/Models/Architecture/BookAnnotator.swift:332: function too long, lines 97, limit 50
- MarkView/Models/Architecture/BookAnnotator.swift:254: function too complex, complexity 14, limit 10
- MarkView/Models/Architecture/BookAnnotator.swift:446: function too complex, complexity 12, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
