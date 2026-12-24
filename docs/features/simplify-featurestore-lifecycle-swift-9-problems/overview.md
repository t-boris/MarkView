---
type: feature
id: simplify-featurestore-lifecycle-swift-9-problems
title: Simplify FeatureStore+Lifecycle.swift (9 problems)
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

# Simplify FeatureStore+Lifecycle.swift (9 problems)

## Idea

From the Project Audit.

- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift:10: type too large, lines 680, limit 300
- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift:352: too many parameters, parameters 10, limit 5
- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift:415: too many parameters, parameters 10, limit 5
- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift: file too large, lines 924, limit 500
- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift:657: function too long, lines 53, limit 50
- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift:657: function too complex, complexity 13, limit 10
- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift:196: function too complex, complexity 12, limit 10
- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift:920: too many parameters, parameters 6, limit 5
- MarkView/Models/Lifecycle/FeatureStore+Lifecycle.swift:657: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
