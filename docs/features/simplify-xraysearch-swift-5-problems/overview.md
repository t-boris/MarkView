---
type: feature
id: simplify-xraysearch-swift-5-problems
title: Simplify XRaySearch.swift (5 problems)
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

# Simplify XRaySearch.swift (5 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/XRaySearch.swift:178: function too long, lines 83, limit 50
- MarkView/Models/Architecture/XRaySearch.swift:273: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/XRaySearch.swift:93: too many parameters, parameters 8, limit 5
- MarkView/Models/Architecture/XRaySearch.swift:178: too many parameters, parameters 7, limit 5
- MarkView/Models/Architecture/XRaySearch.swift:273: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
