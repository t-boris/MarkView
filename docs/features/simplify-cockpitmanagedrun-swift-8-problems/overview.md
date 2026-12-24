---
type: feature
id: simplify-cockpitmanagedrun-swift-8-problems
title: Simplify CockpitManagedRun.swift (8 problems)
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

# Simplify CockpitManagedRun.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitManagedRun.swift:420: function too complex, complexity 46, limit 10
- MarkView/Models/Cockpit/CockpitManagedRun.swift: file too large, lines 652, limit 500
- MarkView/Models/Cockpit/CockpitManagedRun.swift:319: function too long, lines 89, limit 50
- MarkView/Models/Cockpit/CockpitManagedRun.swift:420: function too long, lines 57, limit 50
- MarkView/Models/Cockpit/CockpitManagedRun.swift:319: function too complex, complexity 20, limit 10
- MarkView/Models/Cockpit/CockpitManagedRun.swift:550: function too complex, complexity 14, limit 10
- MarkView/Models/Cockpit/CockpitManagedRun.swift:319: too many parameters, parameters 7, limit 5
- MarkView/Models/Cockpit/CockpitManagedRun.swift:420: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
