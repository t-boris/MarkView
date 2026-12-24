---
type: feature
id: simplify-processgraph-swift-5-problems
title: Simplify ProcessGraph.swift (5 problems)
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

# Simplify ProcessGraph.swift (5 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/ProcessGraph.swift:116: function too complex, complexity 52, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/ProcessGraph.swift:39: too many parameters, parameters 9, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/ProcessGraph.swift:116: function too long, lines 65, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/ProcessGraph.swift:99: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/ProcessGraph.swift:65: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
