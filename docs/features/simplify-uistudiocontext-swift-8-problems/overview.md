---
type: feature
id: simplify-uistudiocontext-swift-8-problems
title: Simplify UIStudioContext.swift (8 problems)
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

# Simplify UIStudioContext.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioContext.swift: file too large, lines 525, limit 500
- MarkView/Models/UIStudio/UIStudioContext.swift:46: function too long, lines 72, limit 50
- MarkView/Models/UIStudio/UIStudioContext.swift:46: function too complex, complexity 21, limit 10
- MarkView/Models/UIStudio/UIStudioContext.swift:292: function too complex, complexity 16, limit 10
- MarkView/Models/UIStudio/UIStudioContext.swift:456: function too complex, complexity 13, limit 10
- MarkView/Models/UIStudio/UIStudioContext.swift:368: function too complex, complexity 12, limit 10
- MarkView/Models/UIStudio/UIStudioContext.swift:245: function too complex, complexity 11, limit 10
- MarkView/Models/UIStudio/UIStudioContext.swift:407: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
