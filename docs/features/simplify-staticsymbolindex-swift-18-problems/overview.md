---
type: feature
id: simplify-staticsymbolindex-swift-18-problems
title: Simplify StaticSymbolIndex.swift (18 problems)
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

# Simplify StaticSymbolIndex.swift (18 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:350: function too long, lines 141, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:523: function too long, lines 112, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:350: function too complex, complexity 78, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:523: function too complex, complexity 33, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:108: too many parameters, parameters 9, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:523: nesting too deep, levels 8, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift: file too large, lines 969, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:504: type too large, lines 412, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:790: function too long, lines 81, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:197: function too long, lines 60, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:646: function too long, lines 53, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:790: function too complex, complexity 22, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:880: function too complex, complexity 17, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:646: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:745: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:86: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:144: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolIndex.swift:790: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
