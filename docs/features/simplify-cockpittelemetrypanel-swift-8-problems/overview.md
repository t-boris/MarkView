---
type: feature
id: simplify-cockpittelemetrypanel-swift-8-problems
title: Simplify CockpitTelemetryPanel.swift (8 problems)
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

# Simplify CockpitTelemetryPanel.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Views/Cockpit/CockpitTelemetryPanel.swift:6: type too large, lines 315, limit 300
- MarkView/Views/Cockpit/CockpitTelemetryPanel.swift:208: function too long, lines 77, limit 50
- MarkView/Views/Cockpit/CockpitTelemetryPanel.swift:112: function too long, lines 65, limit 50
- MarkView/Views/Cockpit/CockpitTelemetryPanel.swift:208: function too complex, complexity 18, limit 10
- MarkView/Views/Cockpit/CockpitTelemetryPanel.swift:112: function too complex, complexity 17, limit 10
- MarkView/Views/Cockpit/CockpitTelemetryPanel.swift:68: nesting too deep, levels 6, limit 4
- MarkView/Views/Cockpit/CockpitTelemetryPanel.swift:208: nesting too deep, levels 6, limit 4
- MarkView/Views/Cockpit/CockpitTelemetryPanel.swift:293: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
