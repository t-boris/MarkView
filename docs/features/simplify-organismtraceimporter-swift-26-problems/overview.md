---
type: feature
id: simplify-organismtraceimporter-swift-26-problems
title: Simplify OrganismTraceImporter.swift (26 problems)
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

# Simplify OrganismTraceImporter.swift (26 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift: file too large, lines 1474, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:6: type too large, lines 1289, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:999: function too complex, complexity 26, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:346: function too long, lines 86, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:480: function too long, lines 70, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:876: function too long, lines 62, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:1324: function too long, lines 62, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:12: function too long, lines 58, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:729: function too long, lines 55, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:999: function too long, lines 54, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:346: function too complex, complexity 24, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:480: function too complex, complexity 22, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:1153: function too complex, complexity 17, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:1249: function too complex, complexity 16, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:1324: function too complex, complexity 16, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:691: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:729: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:1191: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:1300: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:652: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:973: function too complex, complexity 11, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:946: too many parameters, parameters 8, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:480: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:844: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:999: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismTraceImporter.swift:1249: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
