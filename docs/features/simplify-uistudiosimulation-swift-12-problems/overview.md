---
type: feature
id: simplify-uistudiosimulation-swift-12-problems
title: Simplify UIStudioSimulation.swift (12 problems)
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

# Simplify UIStudioSimulation.swift (12 problems)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioSimulation.swift:557: function too complex, complexity 38, limit 10
- MarkView/Models/UIStudio/UIStudioSimulation.swift:337: function too complex, complexity 27, limit 10
- MarkView/Models/UIStudio/UIStudioSimulation.swift: file too large, lines 806, limit 500
- MarkView/Models/UIStudio/UIStudioSimulation.swift:557: function too long, lines 88, limit 50
- MarkView/Models/UIStudio/UIStudioSimulation.swift:337: function too long, lines 74, limit 50
- MarkView/Models/UIStudio/UIStudioSimulation.swift:251: function too complex, complexity 20, limit 10
- MarkView/Models/UIStudio/UIStudioSimulation.swift:657: function too complex, complexity 18, limit 10
- MarkView/Models/UIStudio/UIStudioSimulation.swift:738: function too complex, complexity 14, limit 10
- MarkView/Models/UIStudio/UIStudioSimulation.swift:524: function too complex, complexity 12, limit 10
- MarkView/Models/UIStudio/UIStudioSimulation.swift:337: too many parameters, parameters 8, limit 5
- MarkView/Models/UIStudio/UIStudioSimulation.swift:738: too many parameters, parameters 8, limit 5
- MarkView/Models/UIStudio/UIStudioSimulation.swift:557: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
