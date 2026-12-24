---
type: feature
id: simplify-staticdependencytracertests-swift-21-problems
title: Simplify StaticDependencyTracerTests.swift (21 problems)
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

# Simplify StaticDependencyTracerTests.swift (21 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift: file too large, lines 1647, limit 500
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:4: type too large, lines 1483, limit 300
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:1330: function too long, lines 106, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:12: too many parameters, parameters 12, limit 5
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:1549: function too long, lines 95, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:1445: function too long, lines 93, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:168: function too long, lines 88, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:844: function too long, lines 85, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:1163: function too long, lines 84, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:267: function too long, lines 79, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:937: function too long, lines 77, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:83: function too long, lines 76, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:484: function too long, lines 72, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:1021: function too long, lines 71, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:1256: function too long, lines 69, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:619: function too long, lines 62, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:357: function too long, lines 61, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:1098: function too long, lines 60, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:691: function too long, lines 59, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:778: function too long, lines 59, limit 50
- Packages/MarkViewCore/Tests/MarkViewCoreTests/StaticDependencyTracerTests.swift:43: too many parameters, parameters 8, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
