---
type: feature
id: simplify-graphperformanceprobe-swift-11-problems
title: Simplify GraphPerformanceProbe.swift (11 problems)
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

# Simplify GraphPerformanceProbe.swift (11 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/GraphPerformanceProbe.swift:13: type too large, lines 308, limit 300
- MarkViewHostedTests/GraphPerformanceProbe.swift:84: function too long, lines 74, limit 50
- MarkViewHostedTests/GraphPerformanceProbe.swift:159: function too long, lines 58, limit 50
- MarkViewHostedTests/GraphPerformanceProbe.swift:219: function too long, lines 56, limit 50
- MarkViewHostedTests/GraphPerformanceProbe.swift:275: function too long, lines 51, limit 50
- MarkViewHostedTests/GraphPerformanceProbe.swift:84: function too complex, complexity 14, limit 10
- MarkViewHostedTests/GraphPerformanceProbe.swift:159: function too complex, complexity 11, limit 10
- MarkViewHostedTests/GraphPerformanceProbe.swift:84: nesting too deep, levels 6, limit 4
- MarkViewHostedTests/GraphPerformanceProbe.swift:219: nesting too deep, levels 6, limit 4
- MarkViewHostedTests/GraphPerformanceProbe.swift:36: nesting too deep, levels 5, limit 4
- MarkViewHostedTests/GraphPerformanceProbe.swift:159: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
