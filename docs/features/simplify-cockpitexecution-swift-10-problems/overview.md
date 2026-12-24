---
type: feature
id: simplify-cockpitexecution-swift-10-problems
title: Simplify CockpitExecution.swift (10 problems)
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

# Simplify CockpitExecution.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitExecution.swift:19: type too large, lines 695, limit 300
- MarkView/Models/Cockpit/CockpitExecution.swift:115: function too long, lines 146, limit 50
- MarkView/Models/Cockpit/CockpitExecution.swift:115: function too complex, complexity 43, limit 10
- MarkView/Models/Cockpit/CockpitExecution.swift:738: function too complex, complexity 30, limit 10
- MarkView/Models/Cockpit/CockpitExecution.swift: file too large, lines 838, limit 500
- MarkView/Models/Cockpit/CockpitExecution.swift:738: function too long, lines 72, limit 50
- MarkView/Models/Cockpit/CockpitExecution.swift: complex file that changes often, 18 changes in 12 months, complexity 209
- MarkView/Models/Cockpit/CockpitExecution.swift:348: function too complex, complexity 12, limit 10
- MarkView/Models/Cockpit/CockpitExecution.swift:115: nesting too deep, levels 6, limit 4
- MarkView/Models/Cockpit/CockpitExecution.swift:738: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
