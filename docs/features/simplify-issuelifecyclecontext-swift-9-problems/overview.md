---
type: feature
id: simplify-issuelifecyclecontext-swift-9-problems
title: Simplify IssueLifecycleContext.swift (9 problems)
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

# Simplify IssueLifecycleContext.swift (9 problems)

## Idea

From the Project Audit.

- MarkView/Models/Lifecycle/IssueLifecycleContext.swift:242: too many parameters, parameters 16, limit 5
- MarkView/Models/Lifecycle/IssueLifecycleContext.swift: file too large, lines 713, limit 500
- MarkView/Models/Lifecycle/IssueLifecycleContext.swift:285: type too large, lines 372, limit 300
- MarkView/Models/Lifecycle/IssueLifecycleContext.swift:443: function too complex, complexity 15, limit 10
- MarkView/Models/Lifecycle/IssueLifecycleContext.swift:504: function too complex, complexity 13, limit 10
- MarkView/Models/Lifecycle/IssueLifecycleContext.swift:546: function too complex, complexity 13, limit 10
- MarkView/Models/Lifecycle/IssueLifecycleContext.swift:488: function too complex, complexity 12, limit 10
- MarkView/Models/Lifecycle/IssueLifecycleContext.swift:275: too many parameters, parameters 6, limit 5
- MarkView/Models/Lifecycle/IssueLifecycleContext.swift:164: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
