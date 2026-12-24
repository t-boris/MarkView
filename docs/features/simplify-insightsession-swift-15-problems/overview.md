---
type: feature
id: simplify-insightsession-swift-15-problems
title: Simplify InsightSession.swift (15 problems)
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

# Simplify InsightSession.swift (15 problems)

## Idea

From the Project Audit.

- MarkView/Models/Insight/InsightSession.swift: file too large, lines 1421, limit 500
- MarkView/Models/Insight/InsightSession.swift:33: type too large, lines 895, limit 300
- MarkView/Models/Insight/InsightSession.swift:901: nesting too deep, levels 8, limit 4
- MarkView/Models/Insight/InsightSession.swift:901: function too long, lines 94, limit 50
- MarkView/Models/Insight/InsightSession.swift:788: function too long, lines 75, limit 50
- MarkView/Models/Insight/InsightSession.swift:1142: function too long, lines 59, limit 50
- MarkView/Models/Insight/InsightSession.swift:575: function too long, lines 51, limit 50
- MarkView/Models/Insight/InsightSession.swift:901: function too complex, complexity 21, limit 10
- MarkView/Models/Insight/InsightSession.swift:788: function too complex, complexity 17, limit 10
- MarkView/Models/Insight/InsightSession.swift:245: function too complex, complexity 13, limit 10
- MarkView/Models/Insight/InsightSession.swift:336: function too complex, complexity 12, limit 10
- MarkView/Models/Insight/InsightSession.swift:1250: function too complex, complexity 11, limit 10
- MarkView/Models/Insight/InsightSession.swift:147: too many parameters, parameters 6, limit 5
- MarkView/Models/Insight/InsightSession.swift:245: nesting too deep, levels 5, limit 4
- MarkView/Models/Insight/InsightSession.swift:788: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
