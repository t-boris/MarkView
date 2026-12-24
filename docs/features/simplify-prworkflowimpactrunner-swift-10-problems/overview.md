---
type: feature
id: simplify-prworkflowimpactrunner-swift-10-problems
title: Simplify PRWorkflowImpactRunner.swift (10 problems)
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

# Simplify PRWorkflowImpactRunner.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:6: type too large, lines 375, limit 300
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:22: function too long, lines 98, limit 50
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:351: function too complex, complexity 19, limit 10
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:297: function too complex, complexity 14, limit 10
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:231: function too complex, complexity 13, limit 10
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:22: function too complex, complexity 12, limit 10
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:22: too many parameters, parameters 8, limit 5
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:22: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:259: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/PRWorkflowImpactRunner.swift:351: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
