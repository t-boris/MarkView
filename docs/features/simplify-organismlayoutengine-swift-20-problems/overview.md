---
type: feature
id: simplify-organismlayoutengine-swift-20-problems
title: Simplify OrganismLayoutEngine.swift (20 problems)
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

# Simplify OrganismLayoutEngine.swift (20 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift: file too large, lines 1050, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:5: type too large, lines 906, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:76: function too long, lines 171, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:378: function too long, lines 139, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:378: function too complex, complexity 34, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:76: function too complex, complexity 27, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:268: function too long, lines 96, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:585: function too long, lines 84, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:885: function too long, lines 84, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:781: function too long, lines 78, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:781: function too complex, complexity 20, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:885: function too complex, complexity 15, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:585: function too complex, complexity 14, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:268: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:885: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:76: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:885: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:378: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:682: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismLayoutEngine.swift:781: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
