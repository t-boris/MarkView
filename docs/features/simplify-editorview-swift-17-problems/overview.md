---
type: feature
id: simplify-editorview-swift-17-problems
title: Simplify EditorView.swift (17 problems)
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

# Simplify EditorView.swift (17 problems)

## Idea

From the Project Audit.

- MarkView/Views/Workspace/EditorView.swift: file too large, lines 1155, limit 500
- MarkView/Views/Workspace/EditorView.swift:9: type too large, lines 658, limit 300
- MarkView/Views/Workspace/EditorView.swift:637: function too long, lines 116, limit 50
- MarkView/Views/Workspace/EditorView.swift: complex file that changes often, 37 changes in 12 months, complexity 199
- MarkView/Views/Workspace/EditorView.swift:388: function too complex, complexity 29, limit 10
- MarkView/Views/Workspace/EditorView.swift:93: type too large, lines 592, limit 300
- MarkView/Views/Workspace/EditorView.swift:388: function too long, lines 99, limit 50
- MarkView/Views/Workspace/EditorView.swift:155: function too long, lines 68, limit 50
- MarkView/Views/Workspace/EditorView.swift:550: function too long, lines 65, limit 50
- MarkView/Views/Workspace/EditorView.swift:550: function too complex, complexity 19, limit 10
- MarkView/Views/Workspace/EditorView.swift:637: function too complex, complexity 15, limit 10
- MarkView/Views/Workspace/EditorView.swift:959: function too complex, complexity 11, limit 10
- MarkView/Views/Workspace/EditorView.swift:27: nesting too deep, levels 5, limit 4
- MarkView/Views/Workspace/EditorView.swift:550: nesting too deep, levels 5, limit 4
- MarkView/Views/Workspace/EditorView.swift:637: nesting too deep, levels 5, limit 4
- MarkView/Views/Workspace/EditorView.swift:1036: nesting too deep, levels 5, limit 4
- MarkView/Views/Workspace/EditorView.swift:1064: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
