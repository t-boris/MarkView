---
type: feature
id: simplify-codearchitecture-swift-15-problems
title: Simplify CodeArchitecture.swift (15 problems)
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

# Simplify CodeArchitecture.swift (15 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/CodeArchitecture.swift:8: type too large, lines 679, limit 300
- MarkView/Models/Architecture/CodeArchitecture.swift:39: function too long, lines 109, limit 50
- MarkView/Models/Architecture/CodeArchitecture.swift:39: function too complex, complexity 42, limit 10
- MarkView/Models/Architecture/CodeArchitecture.swift: file too large, lines 918, limit 500
- MarkView/Models/Architecture/CodeArchitecture.swift:246: function too long, lines 62, limit 50
- MarkView/Models/Architecture/CodeArchitecture.swift:370: function too long, lines 57, limit 50
- MarkView/Models/Architecture/CodeArchitecture.swift:428: function too long, lines 54, limit 50
- MarkView/Models/Architecture/CodeArchitecture.swift:246: function too complex, complexity 25, limit 10
- MarkView/Models/Architecture/CodeArchitecture.swift:535: function too complex, complexity 25, limit 10
- MarkView/Models/Architecture/CodeArchitecture.swift:370: function too complex, complexity 21, limit 10
- MarkView/Models/Architecture/CodeArchitecture.swift:320: function too complex, complexity 15, limit 10
- MarkView/Models/Architecture/CodeArchitecture.swift:815: too many parameters, parameters 7, limit 5
- MarkView/Models/Architecture/CodeArchitecture.swift:246: too many parameters, parameters 6, limit 5
- MarkView/Models/Architecture/CodeArchitecture.swift:39: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/CodeArchitecture.swift:370: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
