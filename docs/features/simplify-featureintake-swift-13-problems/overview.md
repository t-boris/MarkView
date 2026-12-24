---
type: feature
id: simplify-featureintake-swift-13-problems
title: Simplify FeatureIntake.swift (13 problems)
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

# Simplify FeatureIntake.swift (13 problems)

## Idea

From the Project Audit.

- MarkView/Models/Lifecycle/FeatureIntake.swift:141: function too long, lines 107, limit 50
- MarkView/Models/Lifecycle/FeatureIntake.swift: file too large, lines 709, limit 500
- MarkView/Models/Lifecycle/FeatureIntake.swift:290: function too long, lines 73, limit 50
- MarkView/Models/Lifecycle/FeatureIntake.swift:64: function too long, lines 65, limit 50
- MarkView/Models/Lifecycle/FeatureIntake.swift:481: function too long, lines 62, limit 50
- MarkView/Models/Lifecycle/FeatureIntake.swift:141: function too complex, complexity 18, limit 10
- MarkView/Models/Lifecycle/FeatureIntake.swift:290: function too complex, complexity 15, limit 10
- MarkView/Models/Lifecycle/FeatureIntake.swift:64: function too complex, complexity 12, limit 10
- MarkView/Models/Lifecycle/FeatureIntake.swift:564: function too complex, complexity 12, limit 10
- MarkView/Models/Lifecycle/FeatureIntake.swift:481: function too complex, complexity 11, limit 10
- MarkView/Models/Lifecycle/FeatureIntake.swift:290: nesting too deep, levels 5, limit 4
- MarkView/Models/Lifecycle/FeatureIntake.swift:375: nesting too deep, levels 5, limit 4
- MarkView/Models/Lifecycle/FeatureIntake.swift:447: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
