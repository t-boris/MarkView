---
type: feature
id: simplify-deploymentdiscovery-swift-16-problems
title: Simplify DeploymentDiscovery.swift (16 problems)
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

# Simplify DeploymentDiscovery.swift (16 problems)

## Idea

From the Project Audit.

- MarkView/Models/Deployments/DeploymentDiscovery.swift:86: function too long, lines 107, limit 50
- MarkView/Models/Deployments/DeploymentDiscovery.swift:86: function too complex, complexity 70, limit 10
- MarkView/Models/Deployments/DeploymentDiscovery.swift:215: function too complex, complexity 30, limit 10
- MarkView/Models/Deployments/DeploymentDiscovery.swift:443: function too complex, complexity 26, limit 10
- MarkView/Models/Deployments/DeploymentDiscovery.swift: file too large, lines 579, limit 500
- MarkView/Models/Deployments/DeploymentDiscovery.swift:45: type too large, lines 467, limit 300
- MarkView/Models/Deployments/DeploymentDiscovery.swift:215: function too long, lines 55, limit 50
- MarkView/Models/Deployments/DeploymentDiscovery.swift:289: function too complex, complexity 23, limit 10
- MarkView/Models/Deployments/DeploymentDiscovery.swift:56: function too complex, complexity 19, limit 10
- MarkView/Models/Deployments/DeploymentDiscovery.swift:423: function too complex, complexity 17, limit 10
- MarkView/Models/Deployments/DeploymentDiscovery.swift:375: function too complex, complexity 11, limit 10
- MarkView/Models/Deployments/DeploymentDiscovery.swift:562: function too complex, complexity 11, limit 10
- MarkView/Models/Deployments/DeploymentDiscovery.swift:289: nesting too deep, levels 6, limit 4
- MarkView/Models/Deployments/DeploymentDiscovery.swift:86: nesting too deep, levels 5, limit 4
- MarkView/Models/Deployments/DeploymentDiscovery.swift:351: nesting too deep, levels 5, limit 4
- MarkView/Models/Deployments/DeploymentDiscovery.swift:375: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
