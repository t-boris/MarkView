---
type: feature
id: simplify-issuetransitionlog-swift-11-problems
title: Simplify IssueTransitionLog.swift (11 problems)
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

# Simplify IssueTransitionLog.swift (11 problems)

## Idea

From the Project Audit.

- MarkView/Models/Lifecycle/IssueTransitionLog.swift:88: too many parameters, parameters 22, limit 5
- MarkView/Models/Lifecycle/IssueTransitionLog.swift: file too large, lines 659, limit 500
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:401: function too complex, complexity 11, limit 10
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:608: too many parameters, parameters 8, limit 5
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:623: too many parameters, parameters 8, limit 5
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:637: too many parameters, parameters 8, limit 5
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:575: too many parameters, parameters 7, limit 5
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:617: too many parameters, parameters 7, limit 5
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:452: too many parameters, parameters 6, limit 5
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:652: too many parameters, parameters 6, limit 5
- MarkView/Models/Lifecycle/IssueTransitionLog.swift:497: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
