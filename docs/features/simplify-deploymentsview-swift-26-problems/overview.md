---
type: feature
id: simplify-deploymentsview-swift-26-problems
title: Simplify DeploymentsView.swift (26 problems)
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

# Simplify DeploymentsView.swift (26 problems)

## Idea

From the Project Audit.

- MarkView/Views/Deployments/DeploymentsView.swift: file too large, lines 1134, limit 500
- MarkView/Views/Deployments/DeploymentsView.swift:173: nesting too deep, levels 10, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:523: nesting too deep, levels 10, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:865: nesting too deep, levels 10, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:432: nesting too deep, levels 7, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:708: nesting too deep, levels 7, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:265: type too large, lines 429, limit 300
- MarkView/Views/Deployments/DeploymentsView.swift:865: function too long, lines 97, limit 50
- MarkView/Views/Deployments/DeploymentsView.swift:173: function too long, lines 75, limit 50
- MarkView/Views/Deployments/DeploymentsView.swift:963: function too long, lines 53, limit 50
- MarkView/Views/Deployments/DeploymentsView.swift:288: function too complex, complexity 13, limit 10
- MarkView/Views/Deployments/DeploymentsView.swift:173: function too complex, complexity 11, limit 10
- MarkView/Views/Deployments/DeploymentsView.swift:523: function too complex, complexity 11, limit 10
- MarkView/Views/Deployments/DeploymentsView.swift:411: too many parameters, parameters 7, limit 5
- MarkView/Views/Deployments/DeploymentsView.swift:21: nesting too deep, levels 6, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:383: nesting too deep, levels 6, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:567: nesting too deep, levels 6, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:624: nesting too deep, levels 6, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:963: nesting too deep, levels 6, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:1096: nesting too deep, levels 6, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:61: nesting too deep, levels 5, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:125: nesting too deep, levels 5, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:350: nesting too deep, levels 5, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:365: nesting too deep, levels 5, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:477: nesting too deep, levels 5, limit 4
- MarkView/Views/Deployments/DeploymentsView.swift:737: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
