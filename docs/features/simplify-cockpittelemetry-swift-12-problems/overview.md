---
type: feature
id: simplify-cockpittelemetry-swift-12-problems
title: Simplify CockpitTelemetry.swift (12 problems)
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

# Simplify CockpitTelemetry.swift (12 problems)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitTelemetry.swift: file too large, lines 1009, limit 500
- MarkView/Models/Cockpit/CockpitTelemetry.swift:183: function too long, lines 190, limit 50
- MarkView/Models/Cockpit/CockpitTelemetry.swift:710: function too long, lines 152, limit 50
- MarkView/Models/Cockpit/CockpitTelemetry.swift:878: function too long, lines 108, limit 50
- MarkView/Models/Cockpit/CockpitTelemetry.swift:710: function too complex, complexity 58, limit 10
- MarkView/Models/Cockpit/CockpitTelemetry.swift:878: function too complex, complexity 34, limit 10
- MarkView/Models/Cockpit/CockpitTelemetry.swift:183: function too complex, complexity 28, limit 10
- MarkView/Models/Cockpit/CockpitTelemetry.swift:509: type too large, lines 438, limit 300
- MarkView/Models/Cockpit/CockpitTelemetry.swift:118: type too large, lines 348, limit 300
- MarkView/Models/Cockpit/CockpitTelemetry.swift:49: function too complex, complexity 14, limit 10
- MarkView/Models/Cockpit/CockpitTelemetry.swift:878: nesting too deep, levels 6, limit 4
- MarkView/Models/Cockpit/CockpitTelemetry.swift:710: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
