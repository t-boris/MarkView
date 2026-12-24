---
type: feature
id: simplify-staticdependencytracer-swift-24-problems
title: Simplify StaticDependencyTracer.swift (24 problems)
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

# Simplify StaticDependencyTracer.swift (24 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift: file too large, lines 1353, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:6: type too large, lines 1192, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:20: function too long, lines 269, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:345: function too long, lines 171, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:710: function too long, lines 164, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:538: function too long, lines 150, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:20: function too complex, complexity 114, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:1001: function too long, lines 106, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:345: function too complex, complexity 41, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:710: function too complex, complexity 41, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:1001: function too complex, complexity 32, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:710: too many parameters, parameters 9, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:20: nesting too deep, levels 8, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:345: nesting too deep, levels 8, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:897: function too long, lines 87, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:897: function too complex, complexity 25, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:538: function too complex, complexity 20, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:1153: function too complex, complexity 17, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:1262: function too complex, complexity 16, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:345: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:538: too many parameters, parameters 6, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:710: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:1001: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticDependencyTracer.swift:1222: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
