---
type: feature
id: simplify-acpassistant-swift-10-problems
title: Simplify ACPAssistant.swift (10 problems)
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

# Simplify ACPAssistant.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Models/AI/ACPAssistant.swift: file too large, lines 673, limit 500
- MarkView/Models/AI/ACPAssistant.swift:20: type too large, lines 363, limit 300
- MarkView/Models/AI/ACPAssistant.swift:27: function too long, lines 97, limit 50
- MarkView/Models/AI/ACPAssistant.swift:27: function too complex, complexity 21, limit 10
- MarkView/Models/AI/ACPAssistant.swift:261: function too complex, complexity 13, limit 10
- MarkView/Models/AI/ACPAssistant.swift: complex file that changes often, 12 changes in 12 months, complexity 130
- MarkView/Models/AI/ACPAssistant.swift:27: too many parameters, parameters 7, limit 5
- MarkView/Models/AI/ACPAssistant.swift:261: nesting too deep, levels 6, limit 4
- MarkView/Models/AI/ACPAssistant.swift:500: too many parameters, parameters 6, limit 5
- MarkView/Models/AI/ACPAssistant.swift:27: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
