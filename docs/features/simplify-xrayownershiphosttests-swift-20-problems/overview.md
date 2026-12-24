---
type: feature
id: simplify-xrayownershiphosttests-swift-20-problems
title: Simplify XRayOwnershipHostTests.swift (20 problems)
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

# Simplify XRayOwnershipHostTests.swift (20 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/XRayOwnershipHostTests.swift: file too large, lines 1172, limit 500
- MarkViewHostedTests/XRayOwnershipHostTests.swift:251: function too long, lines 167, limit 50
- MarkViewHostedTests/XRayOwnershipHostTests.swift:689: function too long, lines 134, limit 50
- MarkViewHostedTests/XRayOwnershipHostTests.swift:419: function too long, lines 121, limit 50
- MarkViewHostedTests/XRayOwnershipHostTests.swift:251: function too complex, complexity 54, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:689: function too complex, complexity 41, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:419: function too complex, complexity 34, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:541: function too long, lines 76, limit 50
- MarkViewHostedTests/XRayOwnershipHostTests.swift:891: function too long, lines 74, limit 50
- MarkViewHostedTests/XRayOwnershipHostTests.swift:618: function too long, lines 70, limit 50
- MarkViewHostedTests/XRayOwnershipHostTests.swift:824: function too long, lines 66, limit 50
- MarkViewHostedTests/XRayOwnershipHostTests.swift:1108: function too long, lines 62, limit 50
- MarkViewHostedTests/XRayOwnershipHostTests.swift:541: function too complex, complexity 22, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:618: function too complex, complexity 19, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:891: function too complex, complexity 15, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:824: function too complex, complexity 14, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:1047: function too complex, complexity 13, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:1108: function too complex, complexity 12, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:162: function too complex, complexity 11, limit 10
- MarkViewHostedTests/XRayOwnershipHostTests.swift:968: function too complex, complexity 11, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
