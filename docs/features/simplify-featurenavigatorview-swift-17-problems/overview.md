---
type: feature
id: simplify-featurenavigatorview-swift-17-problems
title: Simplify FeatureNavigatorView.swift (17 problems)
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

# Simplify FeatureNavigatorView.swift (17 problems)

## Idea

From the Project Audit.

- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:707: function too complex, complexity 29, limit 10
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:20: nesting too deep, levels 8, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:333: nesting too deep, levels 8, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:707: nesting too deep, levels 8, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:829: nesting too deep, levels 7, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift: file too large, lines 969, limit 500
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:707: function too long, lines 90, limit 50
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:333: function too long, lines 60, limit 50
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift: complex file that changes often, 14 changes in 12 months, complexity 210
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:493: function too complex, complexity 12, limit 10
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:20: function too complex, complexity 11, limit 10
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:146: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:171: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:445: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:493: nesting too deep, levels 6, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:290: nesting too deep, levels 5, limit 4
- MarkView/Views/Lifecycle/FeatureNavigatorView.swift:806: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
