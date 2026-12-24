---
type: feature
id: simplify-databaseexplorer-swift-11-problems
title: Simplify DatabaseExplorer.swift (11 problems)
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

# Simplify DatabaseExplorer.swift (11 problems)

## Idea

From the Project Audit.

- MarkView/Models/Deployments/DatabaseExplorer.swift:211: function too complex, complexity 26, limit 10
- MarkView/Models/Deployments/DatabaseExplorer.swift: file too large, lines 543, limit 500
- MarkView/Models/Deployments/DatabaseExplorer.swift:211: function too long, lines 60, limit 50
- MarkView/Models/Deployments/DatabaseExplorer.swift:28: function too complex, complexity 21, limit 10
- MarkView/Models/Deployments/DatabaseExplorer.swift:136: function too complex, complexity 17, limit 10
- MarkView/Models/Deployments/DatabaseExplorer.swift:277: function too complex, complexity 13, limit 10
- MarkView/Models/Deployments/DatabaseExplorer.swift:315: function too complex, complexity 13, limit 10
- MarkView/Models/Deployments/DatabaseExplorer.swift:103: function too complex, complexity 12, limit 10
- MarkView/Models/Deployments/DatabaseExplorer.swift:211: nesting too deep, levels 6, limit 4
- MarkView/Models/Deployments/DatabaseExplorer.swift:136: nesting too deep, levels 5, limit 4
- MarkView/Models/Deployments/DatabaseExplorer.swift:315: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
