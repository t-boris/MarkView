---
type: feature
id: simplify-cockpitsession-recovery-swift-17-problems
title: Simplify CockpitSession+Recovery.swift (17 problems)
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

# Simplify CockpitSession+Recovery.swift (17 problems)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:186: function too long, lines 209, limit 50
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:407: function too long, lines 149, limit 50
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:43: function too long, lines 134, limit 50
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:407: function too complex, complexity 31, limit 10
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:186: function too complex, complexity 28, limit 10
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:43: function too complex, complexity 27, limit 10
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift: file too large, lines 822, limit 500
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:570: function too long, lines 63, limit 50
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:570: function too complex, complexity 13, limit 10
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:635: function too complex, complexity 11, limit 10
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:695: function too complex, complexity 11, limit 10
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:43: too many parameters, parameters 8, limit 5
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:43: nesting too deep, levels 5, limit 4
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:186: nesting too deep, levels 5, limit 4
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:407: nesting too deep, levels 5, limit 4
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:570: nesting too deep, levels 5, limit 4
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:635: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
