---
type: feature
id: simplify-filetreeview-swift-23-problems
title: Simplify FileTreeView.swift (23 problems)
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

# Simplify FileTreeView.swift (23 problems)

## Idea

From the Project Audit.

- MarkView/Views/Workspace/FileTreeView.swift: file too large, lines 1399, limit 500
- MarkView/Views/Workspace/FileTreeView.swift:7: type too large, lines 1187, limit 300
- MarkView/Views/Workspace/FileTreeView.swift:876: nesting too deep, levels 7, limit 4
- MarkView/Views/Workspace/FileTreeView.swift:294: function too long, lines 81, limit 50
- MarkView/Views/Workspace/FileTreeView.swift:876: function too long, lines 56, limit 50
- MarkView/Views/Workspace/FileTreeView.swift:936: function too long, lines 53, limit 50
- MarkView/Views/Workspace/FileTreeView.swift: complex file that changes often, 20 changes in 12 months, complexity 343
- MarkView/Views/Workspace/FileTreeView.swift:838: function too complex, complexity 16, limit 10
- MarkView/Views/Workspace/FileTreeView.swift:750: function too complex, complexity 15, limit 10
- MarkView/Views/Workspace/FileTreeView.swift:876: function too complex, complexity 15, limit 10
- MarkView/Views/Workspace/FileTreeView.swift:1166: function too complex, complexity 15, limit 10
- MarkView/Views/Workspace/FileTreeView.swift:800: function too complex, complexity 14, limit 10
- MarkView/Views/Workspace/FileTreeView.swift:641: function too complex, complexity 12, limit 10
- MarkView/Views/Workspace/FileTreeView.swift:936: function too complex, complexity 12, limit 10
- MarkView/Views/Workspace/FileTreeView.swift:294: function too complex, complexity 11, limit 10
- MarkView/Views/Workspace/FileTreeView.swift:172: nesting too deep, levels 6, limit 4
- MarkView/Views/Workspace/FileTreeView.swift:508: nesting too deep, levels 6, limit 4
- MarkView/Views/Workspace/FileTreeView.swift:555: nesting too deep, levels 6, limit 4
- MarkView/Views/Workspace/FileTreeView.swift:936: nesting too deep, levels 6, limit 4
- MarkView/Views/Workspace/FileTreeView.swift:294: nesting too deep, levels 5, limit 4
- MarkView/Views/Workspace/FileTreeView.swift:410: nesting too deep, levels 5, limit 4
- MarkView/Views/Workspace/FileTreeView.swift:1064: nesting too deep, levels 5, limit 4
- MarkView/Views/Workspace/FileTreeView.swift:1283: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
