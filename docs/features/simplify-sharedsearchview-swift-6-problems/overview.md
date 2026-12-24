---
type: feature
id: simplify-sharedsearchview-swift-6-problems
title: Simplify SharedSearchView.swift (6 problems)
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

# Simplify SharedSearchView.swift (6 problems)

## Idea

From the Project Audit.

- MarkView/Views/Workspace/SharedSearchView.swift:182: nesting too deep, levels 8, limit 4
- MarkView/Views/Workspace/SharedSearchView.swift:182: function too long, lines 93, limit 50
- MarkView/Views/Workspace/SharedSearchView.swift:324: function too long, lines 66, limit 50
- MarkView/Views/Workspace/SharedSearchView.swift:80: function too complex, complexity 18, limit 10
- MarkView/Views/Workspace/SharedSearchView.swift:182: function too complex, complexity 17, limit 10
- MarkView/Views/Workspace/SharedSearchView.swift:80: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
