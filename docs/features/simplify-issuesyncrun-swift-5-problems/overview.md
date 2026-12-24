---
type: feature
id: simplify-issuesyncrun-swift-5-problems
title: Simplify IssueSyncRun.swift (5 problems)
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

# Simplify IssueSyncRun.swift (5 problems)

## Idea

From the Project Audit.

- MarkView/Models/Lifecycle/IssueSyncRun.swift:48: function too complex, complexity 27, limit 10
- MarkView/Models/Lifecycle/IssueSyncRun.swift:48: function too long, lines 77, limit 50
- MarkView/Models/Lifecycle/IssueSyncRun.swift:151: function too complex, complexity 12, limit 10
- MarkView/Models/Lifecycle/IssueSyncRun.swift:151: too many parameters, parameters 6, limit 5
- MarkView/Models/Lifecycle/IssueSyncRun.swift:48: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
