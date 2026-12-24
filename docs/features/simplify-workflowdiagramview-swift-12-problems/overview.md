---
type: feature
id: simplify-workflowdiagramview-swift-12-problems
title: Simplify WorkflowDiagramView.swift (12 problems)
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

# Simplify WorkflowDiagramView.swift (12 problems)

## Idea

From the Project Audit.

- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:388: nesting too deep, levels 7, limit 4
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift: file too large, lines 571, limit 500
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:9: type too large, lines 492, limit 300
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:235: function too long, lines 56, limit 50
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:235: function too complex, complexity 21, limit 10
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:204: function too complex, complexity 11, limit 10
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:332: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:441: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:160: nesting too deep, levels 5, limit 4
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:363: nesting too deep, levels 5, limit 4
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:469: nesting too deep, levels 5, limit 4
- MarkView/Views/Lifecycle/WorkflowDiagramView.swift:510: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
