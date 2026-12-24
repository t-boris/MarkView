---
type: feature
id: simplify-cockpitrunscreen-swift-12-problems
title: Simplify CockpitRunScreen.swift (12 problems)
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

# Simplify CockpitRunScreen.swift (12 problems)

## Idea

From the Project Audit.

- MarkView/Views/Cockpit/CockpitRunScreen.swift:159: nesting too deep, levels 8, limit 4
- MarkView/Views/Cockpit/CockpitRunScreen.swift:288: nesting too deep, levels 8, limit 4
- MarkView/Views/Cockpit/CockpitRunScreen.swift:414: nesting too deep, levels 7, limit 4
- MarkView/Views/Cockpit/CockpitRunScreen.swift:4: type too large, lines 419, limit 300
- MarkView/Views/Cockpit/CockpitRunScreen.swift:288: function too long, lines 59, limit 50
- MarkView/Views/Cockpit/CockpitRunScreen.swift:106: function too complex, complexity 17, limit 10
- MarkView/Views/Cockpit/CockpitRunScreen.swift:288: function too complex, complexity 17, limit 10
- MarkView/Views/Cockpit/CockpitRunScreen.swift:26: nesting too deep, levels 6, limit 4
- MarkView/Views/Cockpit/CockpitRunScreen.swift:349: nesting too deep, levels 6, limit 4
- MarkView/Views/Cockpit/CockpitRunScreen.swift:388: nesting too deep, levels 6, limit 4
- MarkView/Views/Cockpit/CockpitRunScreen.swift:106: nesting too deep, levels 5, limit 4
- MarkView/Views/Cockpit/CockpitRunScreen.swift:207: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
