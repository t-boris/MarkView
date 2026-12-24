---
type: feature
id: simplify-cockpitflightpath-swift-6-problems
title: Simplify CockpitFlightPath.swift (6 problems)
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

# Simplify CockpitFlightPath.swift (6 problems)

## Idea

From the Project Audit.

- MarkView/Views/Cockpit/CockpitFlightPath.swift:181: nesting too deep, levels 7, limit 4
- MarkView/Views/Cockpit/CockpitFlightPath.swift:267: function too complex, complexity 15, limit 10
- MarkView/Views/Cockpit/CockpitFlightPath.swift:181: function too complex, complexity 11, limit 10
- MarkView/Views/Cockpit/CockpitFlightPath.swift:232: function too complex, complexity 11, limit 10
- MarkView/Views/Cockpit/CockpitFlightPath.swift:267: nesting too deep, levels 6, limit 4
- MarkView/Views/Cockpit/CockpitFlightPath.swift:329: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
