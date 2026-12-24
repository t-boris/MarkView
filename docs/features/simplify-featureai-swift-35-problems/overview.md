---
type: feature
id: simplify-featureai-swift-35-problems
title: Simplify FeatureAI.swift (35 problems)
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

# Simplify FeatureAI.swift (35 problems)

## Idea

From the Project Audit.

- MarkView/Models/Lifecycle/FeatureAI.swift: file too large, lines 1984, limit 500
- MarkView/Models/Lifecycle/FeatureAI.swift:68: type too large, lines 1592, limit 300
- MarkView/Models/Lifecycle/FeatureAI.swift:722: function too complex, complexity 29, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:722: function too long, lines 98, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:207: function too long, lines 84, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:1127: function too long, lines 77, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:337: function too long, lines 70, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:872: function too long, lines 64, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:1368: function too long, lines 58, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:1065: function too long, lines 56, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:944: function too long, lines 54, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:1912: function too long, lines 51, limit 50
- MarkView/Models/Lifecycle/FeatureAI.swift:337: function too complex, complexity 25, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:207: function too complex, complexity 20, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift: complex file that changes often, 18 changes in 12 months, complexity 390
- MarkView/Models/Lifecycle/FeatureAI.swift:1127: function too complex, complexity 18, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:1480: function too complex, complexity 16, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:304: function too complex, complexity 14, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:31: function too complex, complexity 13, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:1368: function too complex, complexity 13, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:1065: function too complex, complexity 12, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:1838: function too complex, complexity 12, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:48: function too complex, complexity 11, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:872: function too complex, complexity 11, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:1315: function too complex, complexity 11, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:1665: function too complex, complexity 11, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:1912: function too complex, complexity 11, limit 10
- MarkView/Models/Lifecycle/FeatureAI.swift:207: too many parameters, parameters 8, limit 5
- MarkView/Models/Lifecycle/FeatureAI.swift:326: too many parameters, parameters 7, limit 5
- MarkView/Models/Lifecycle/FeatureAI.swift:207: nesting too deep, levels 5, limit 4
- MarkView/Models/Lifecycle/FeatureAI.swift:337: nesting too deep, levels 5, limit 4
- MarkView/Models/Lifecycle/FeatureAI.swift:639: nesting too deep, levels 5, limit 4
- MarkView/Models/Lifecycle/FeatureAI.swift:1315: nesting too deep, levels 5, limit 4
- MarkView/Models/Lifecycle/FeatureAI.swift:1665: nesting too deep, levels 5, limit 4
- MarkView/Models/Lifecycle/FeatureAI.swift:1912: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
