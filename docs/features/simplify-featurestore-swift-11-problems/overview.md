---
type: feature
id: simplify-featurestore-swift-11-problems
title: Simplify FeatureStore.swift (11 problems)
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

# Simplify FeatureStore.swift (11 problems)

## Idea

From the Project Audit.

- MarkView/Models/Lifecycle/FeatureStore.swift:18: type too large, lines 721, limit 300
- MarkView/Models/Lifecycle/FeatureStore.swift: file too large, lines 931, limit 500
- MarkView/Models/Lifecycle/FeatureStore.swift:388: function too long, lines 61, limit 50
- MarkView/Models/Lifecycle/FeatureStore.swift:830: function too complex, complexity 20, limit 10
- MarkView/Models/Lifecycle/FeatureStore.swift:388: function too complex, complexity 19, limit 10
- MarkView/Models/Lifecycle/FeatureStore.swift: complex file that changes often, 18 changes in 12 months, complexity 212
- MarkView/Models/Lifecycle/FeatureStore.swift:110: function too complex, complexity 11, limit 10
- MarkView/Models/Lifecycle/FeatureStore.swift:330: too many parameters, parameters 6, limit 5
- MarkView/Models/Lifecycle/FeatureStore.swift:819: too many parameters, parameters 6, limit 5
- MarkView/Models/Lifecycle/FeatureStore.swift:830: nesting too deep, levels 6, limit 4
- MarkView/Models/Lifecycle/FeatureStore.swift:110: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
