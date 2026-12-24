---
type: feature
id: simplify-cockpitruntimeintegrationhosttests-swift-17-problems
title: Simplify CockpitRuntimeIntegrationHostTests.swift (17 problems)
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

# Simplify CockpitRuntimeIntegrationHostTests.swift (17 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift: file too large, lines 1719, limit 500
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:30: type too large, lines 1351, limit 300
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:537: function too long, lines 631, limit 50
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:31: function too long, lines 396, limit 50
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:1589: function too long, lines 106, limit 50
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:31: function too complex, complexity 105, limit 10
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:537: function too complex, complexity 67, limit 10
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:537: nesting too deep, levels 7, limit 4
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:1387: function too long, lines 75, limit 50
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:1515: function too long, lines 72, limit 50
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:1256: function too long, lines 63, limit 50
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:471: function too long, lines 58, limit 50
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:1325: function too long, lines 57, limit 50
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:1387: function too complex, complexity 15, limit 10
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:1256: function too complex, complexity 11, limit 10
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:1589: function too complex, complexity 11, limit 10
- MarkViewHostedTests/CockpitRuntimeIntegrationHostTests.swift:31: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
