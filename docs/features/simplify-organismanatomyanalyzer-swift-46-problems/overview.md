---
type: feature
id: simplify-organismanatomyanalyzer-swift-46-problems
title: Simplify OrganismAnatomyAnalyzer.swift (46 problems)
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

# Simplify OrganismAnatomyAnalyzer.swift (46 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift: file too large, lines 1991, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:7: type too large, lines 1768, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:320: function too long, lines 139, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:770: function too long, lines 127, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1294: function too long, lines 119, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:770: function too complex, complexity 110, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1015: function too long, lines 106, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:919: function too complex, complexity 77, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:62: function too complex, complexity 64, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1015: function too complex, complexity 57, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1294: function too complex, complexity 48, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1541: function too complex, complexity 38, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:500: function too complex, complexity 36, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1015: too many parameters, parameters 11, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1759: too many parameters, parameters 9, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1541: function too long, lines 97, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:500: function too long, lines 91, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1759: function too long, lines 77, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:623: function too long, lines 70, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1440: function too long, lines 64, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:195: function too long, lines 62, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1663: function too long, lines 59, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:62: function too long, lines 54, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1440: function too complex, complexity 25, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1844: function too complex, complexity 20, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:623: function too complex, complexity 19, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1269: function too complex, complexity 19, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1663: function too complex, complexity 18, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1759: function too complex, complexity 18, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:320: function too complex, complexity 15, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1878: function too complex, complexity 14, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:967: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1139: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1246: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:195: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1180: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1975: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:770: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1541: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1663: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:983: too many parameters, parameters 6, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:195: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:623: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1294: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1440: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyAnalyzer.swift:1952: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
