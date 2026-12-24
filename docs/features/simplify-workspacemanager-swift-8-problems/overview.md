---
type: feature
id: simplify-workspacemanager-swift-8-problems
title: Simplify WorkspaceManager.swift (8 problems)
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

# Simplify WorkspaceManager.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Models/Workspace/WorkspaceManager.swift: complex file that changes often, 55 changes in 12 months, complexity 191
- MarkView/Models/Workspace/WorkspaceManager.swift: file too large, lines 777, limit 500
- MarkView/Models/Workspace/WorkspaceManager.swift:36: type too large, lines 415, limit 300
- MarkView/Models/Workspace/WorkspaceManager.swift:397: function too complex, complexity 17, limit 10
- MarkView/Models/Workspace/WorkspaceManager.swift:308: function too complex, complexity 12, limit 10
- MarkView/Models/Workspace/WorkspaceManager.swift:308: nesting too deep, levels 6, limit 4
- MarkView/Models/Workspace/WorkspaceManager.swift:397: nesting too deep, levels 5, limit 4
- MarkView/Models/Workspace/WorkspaceManager.swift:484: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
