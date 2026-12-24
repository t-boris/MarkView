---
type: feature
id: simplify-organismmodelbuilder-swift-32-problems
title: Simplify OrganismModelBuilder.swift (32 problems)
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

# Simplify OrganismModelBuilder.swift (32 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift: file too large, lines 1391, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:6: type too large, lines 1249, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:71: function too long, lines 155, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:838: function too complex, complexity 35, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:71: function too complex, complexity 31, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:838: function too long, lines 98, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:1024: function too long, lines 52, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:753: function too complex, complexity 17, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:1024: function too complex, complexity 17, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:972: function too complex, complexity 16, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:1150: function too complex, complexity 16, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:1115: function too complex, complexity 14, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:336: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:798: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:242: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:634: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:949: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:442: function too complex, complexity 11, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:531: function too complex, complexity 11, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:685: function too complex, complexity 11, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:1077: function too complex, complexity 11, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:949: too many parameters, parameters 8, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:753: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:798: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:838: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:1024: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:71: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:336: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:709: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:798: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:1099: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismModelBuilder.swift:1150: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
