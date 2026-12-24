---
type: feature
id: simplify-uistudiographql-swift-16-problems
title: Simplify UIStudioGraphQL.swift (16 problems)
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

# Simplify UIStudioGraphQL.swift (16 problems)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioGraphQL.swift:352: function too complex, complexity 38, limit 10
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:856: function too complex, complexity 30, limit 10
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:352: nesting too deep, levels 7, limit 4
- MarkView/Models/UIStudio/UIStudioGraphQL.swift: file too large, lines 940, limit 500
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:352: function too long, lines 92, limit 50
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:856: function too long, lines 83, limit 50
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:795: function too long, lines 59, limit 50
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:704: function too complex, complexity 19, limit 10
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:795: function too complex, complexity 18, limit 10
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:320: function too complex, complexity 13, limit 10
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:159: function too complex, complexity 12, limit 10
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:626: too many parameters, parameters 7, limit 5
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:159: nesting too deep, levels 6, limit 4
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:856: too many parameters, parameters 6, limit 5
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:264: nesting too deep, levels 5, limit 4
- MarkView/Models/UIStudio/UIStudioGraphQL.swift:704: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
