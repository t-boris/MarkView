---
type: feature
id: simplify-uistudiogateway-swift-12-problems
title: Simplify UIStudioGateway.swift (12 problems)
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

# Simplify UIStudioGateway.swift (12 problems)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioGateway.swift:214: function too long, lines 106, limit 50
- MarkView/Models/UIStudio/UIStudioGateway.swift:214: function too complex, complexity 46, limit 10
- MarkView/Models/UIStudio/UIStudioGateway.swift:366: function too complex, complexity 27, limit 10
- MarkView/Models/UIStudio/UIStudioGateway.swift:920: nesting too deep, levels 7, limit 4
- MarkView/Models/UIStudio/UIStudioGateway.swift: file too large, lines 972, limit 500
- MarkView/Models/UIStudio/UIStudioGateway.swift:35: type too large, lines 346, limit 300
- MarkView/Models/UIStudio/UIStudioGateway.swift:471: type too large, lines 319, limit 300
- MarkView/Models/UIStudio/UIStudioGateway.swift:366: function too long, lines 58, limit 50
- MarkView/Models/UIStudio/UIStudioGateway.swift:714: function too complex, complexity 21, limit 10
- MarkView/Models/UIStudio/UIStudioGateway.swift:920: function too complex, complexity 19, limit 10
- MarkView/Models/UIStudio/UIStudioGateway.swift:608: function too complex, complexity 11, limit 10
- MarkView/Models/UIStudio/UIStudioGateway.swift:366: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
