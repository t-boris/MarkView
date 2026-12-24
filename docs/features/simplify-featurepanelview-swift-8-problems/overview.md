---
type: feature
id: simplify-featurepanelview-swift-8-problems
title: Simplify FeaturePanelView.swift (8 problems)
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

# Simplify FeaturePanelView.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Views/Lifecycle/FeaturePanelView.swift:29: nesting too deep, levels 7, limit 4
- MarkView/Views/Lifecycle/FeaturePanelView.swift:142: nesting too deep, levels 7, limit 4
- MarkView/Views/Lifecycle/FeaturePanelView.swift:168: function too long, lines 82, limit 50
- MarkView/Views/Lifecycle/FeaturePanelView.swift:29: function too long, lines 55, limit 50
- MarkView/Views/Lifecycle/FeaturePanelView.swift:168: function too complex, complexity 15, limit 10
- MarkView/Views/Lifecycle/FeaturePanelView.swift:93: function too complex, complexity 11, limit 10
- MarkView/Views/Lifecycle/FeaturePanelView.swift:93: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/FeaturePanelView.swift:168: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
