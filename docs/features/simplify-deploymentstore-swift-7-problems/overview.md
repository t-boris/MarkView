---
type: feature
id: simplify-deploymentstore-swift-7-problems
title: Simplify DeploymentStore.swift (7 problems)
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

# Simplify DeploymentStore.swift (7 problems)

## Idea

From the Project Audit.

- MarkView/Models/Deployments/DeploymentStore.swift: file too large, lines 614, limit 500
- MarkView/Models/Deployments/DeploymentStore.swift:69: type too large, lines 441, limit 300
- MarkView/Models/Deployments/DeploymentStore.swift:304: function too long, lines 64, limit 50
- MarkView/Models/Deployments/DeploymentStore.swift:304: function too complex, complexity 17, limit 10
- MarkView/Models/Deployments/DeploymentStore.swift:589: function too complex, complexity 15, limit 10
- MarkView/Models/Deployments/DeploymentStore.swift:380: function too complex, complexity 11, limit 10
- MarkView/Models/Deployments/DeploymentStore.swift:589: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
