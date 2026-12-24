---
type: feature
id: simplify-cockpitsession-swift-25-problems
title: Simplify CockpitSession.swift (25 problems)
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

# Simplify CockpitSession.swift (25 problems)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitSession.swift: file too large, lines 1593, limit 500
- MarkView/Models/Cockpit/CockpitSession.swift:26: type too large, lines 926, limit 300
- MarkView/Models/Cockpit/CockpitSession.swift:584: function too long, lines 149, limit 50
- MarkView/Models/Cockpit/CockpitSession.swift:584: function too complex, complexity 45, limit 10
- MarkView/Models/Cockpit/CockpitSession.swift: complex file that changes often, 33 changes in 12 months, complexity 409
- MarkView/Models/Cockpit/CockpitSession.swift:964: function too long, lines 94, limit 50
- MarkView/Models/Cockpit/CockpitSession.swift:454: function too long, lines 82, limit 50
- MarkView/Models/Cockpit/CockpitSession.swift:1322: function too long, lines 80, limit 50
- MarkView/Models/Cockpit/CockpitSession.swift:964: function too complex, complexity 25, limit 10
- MarkView/Models/Cockpit/CockpitSession.swift:1322: function too complex, complexity 24, limit 10
- MarkView/Models/Cockpit/CockpitSession.swift:454: function too complex, complexity 17, limit 10
- MarkView/Models/Cockpit/CockpitSession.swift:840: function too complex, complexity 14, limit 10
- MarkView/Models/Cockpit/CockpitSession.swift:785: function too complex, complexity 12, limit 10
- MarkView/Models/Cockpit/CockpitSession.swift:1239: function too complex, complexity 12, limit 10
- MarkView/Models/Cockpit/CockpitSession.swift:426: too many parameters, parameters 7, limit 5
- MarkView/Models/Cockpit/CockpitSession.swift:454: too many parameters, parameters 7, limit 5
- MarkView/Models/Cockpit/CockpitSession.swift:757: too many parameters, parameters 6, limit 5
- MarkView/Models/Cockpit/CockpitSession.swift:785: too many parameters, parameters 6, limit 5
- MarkView/Models/Cockpit/CockpitSession.swift:840: nesting too deep, levels 6, limit 4
- MarkView/Models/Cockpit/CockpitSession.swift:964: nesting too deep, levels 6, limit 4
- MarkView/Models/Cockpit/CockpitSession.swift:1553: nesting too deep, levels 6, limit 4
- MarkView/Models/Cockpit/CockpitSession.swift:322: nesting too deep, levels 5, limit 4
- MarkView/Models/Cockpit/CockpitSession.swift:454: nesting too deep, levels 5, limit 4
- MarkView/Models/Cockpit/CockpitSession.swift:1239: nesting too deep, levels 5, limit 4
- MarkView/Models/Cockpit/CockpitSession.swift:1322: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
