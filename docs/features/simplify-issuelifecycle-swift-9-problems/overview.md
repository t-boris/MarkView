---
type: feature
id: simplify-issuelifecycle-swift-9-problems
title: Simplify IssueLifecycle.swift (9 problems)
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

# Simplify IssueLifecycle.swift (9 problems)

## Idea

From the Project Audit.

- MarkView/Models/Lifecycle/IssueLifecycle.swift:258: too many parameters, parameters 13, limit 5
- MarkView/Models/Lifecycle/IssueLifecycle.swift: file too large, lines 549, limit 500
- MarkView/Models/Lifecycle/IssueLifecycle.swift:494: function too complex, complexity 16, limit 10
- MarkView/Models/Lifecycle/IssueLifecycle.swift:461: function too complex, complexity 15, limit 10
- MarkView/Models/Lifecycle/IssueLifecycle.swift:216: function too complex, complexity 13, limit 10
- MarkView/Models/Lifecycle/IssueLifecycle.swift:345: function too complex, complexity 13, limit 10
- MarkView/Models/Lifecycle/IssueLifecycle.swift:538: too many parameters, parameters 7, limit 5
- MarkView/Models/Lifecycle/IssueLifecycle.swift:203: too many parameters, parameters 6, limit 5
- MarkView/Models/Lifecycle/IssueLifecycle.swift:429: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
