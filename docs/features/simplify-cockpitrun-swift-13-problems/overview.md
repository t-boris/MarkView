---
type: feature
id: simplify-cockpitrun-swift-13-problems
title: Simplify CockpitRun.swift (13 problems)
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

# Simplify CockpitRun.swift (13 problems)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitRun.swift: file too large, lines 1117, limit 500
- MarkView/Models/Cockpit/CockpitRun.swift:4: type too large, lines 774, limit 300
- MarkView/Models/Cockpit/CockpitRun.swift:295: function too complex, complexity 34, limit 10
- MarkView/Models/Cockpit/CockpitRun.swift:249: too many parameters, parameters 14, limit 5
- MarkView/Models/Cockpit/CockpitRun.swift:295: too many parameters, parameters 13, limit 5
- MarkView/Models/Cockpit/CockpitRun.swift:427: too many parameters, parameters 10, limit 5
- MarkView/Models/Cockpit/CockpitRun.swift:295: function too long, lines 79, limit 50
- MarkView/Models/Cockpit/CockpitRun.swift:1045: function too complex, complexity 23, limit 10
- MarkView/Models/Cockpit/CockpitRun.swift: complex file that changes often, 16 changes in 12 months, complexity 298
- MarkView/Models/Cockpit/CockpitRun.swift:249: function too complex, complexity 15, limit 10
- MarkView/Models/Cockpit/CockpitRun.swift:225: function too complex, complexity 11, limit 10
- MarkView/Models/Cockpit/CockpitRun.swift:754: too many parameters, parameters 6, limit 5
- MarkView/Models/Cockpit/CockpitRun.swift:811: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
