---
type: feature
id: simplify-staticsymbolextractor-swift-23-problems
title: Simplify StaticSymbolExtractor.swift (23 problems)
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

# Simplify StaticSymbolExtractor.swift (23 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift: file too large, lines 1466, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:10: type too large, lines 1326, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:364: function too long, lines 242, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:57: function too long, lines 211, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:787: function too long, lines 160, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:1188: function too long, lines 138, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:1067: function too long, lines 118, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:364: function too complex, complexity 52, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:787: function too complex, complexity 49, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:1188: function too complex, complexity 44, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:1067: function too complex, complexity 40, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:57: function too complex, complexity 31, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:57: nesting too deep, levels 7, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:364: nesting too deep, levels 7, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:659: function too long, lines 89, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:990: function too long, lines 74, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:659: function too complex, complexity 25, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:990: function too complex, complexity 19, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:1362: function too complex, complexity 15, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:1387: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:752: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:990: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticSymbolExtractor.swift:1067: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
