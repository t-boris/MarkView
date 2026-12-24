---
type: feature
id: simplify-architecturescanner-swift-23-problems
title: Simplify ArchitectureScanner.swift (23 problems)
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

# Simplify ArchitectureScanner.swift (23 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/ArchitectureScanner.swift: file too large, lines 1061, limit 500
- MarkView/Models/Architecture/ArchitectureScanner.swift:14: type too large, lines 716, limit 300
- MarkView/Models/Architecture/ArchitectureScanner.swift:290: function too long, lines 122, limit 50
- MarkView/Models/Architecture/ArchitectureScanner.swift:922: function too complex, complexity 37, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:290: function too complex, complexity 36, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:56: function too long, lines 77, limit 50
- MarkView/Models/Architecture/ArchitectureScanner.swift:922: function too long, lines 76, limit 50
- MarkView/Models/Architecture/ArchitectureScanner.swift:644: function too complex, complexity 22, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:447: function too complex, complexity 19, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:696: function too complex, complexity 19, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:56: function too complex, complexity 18, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:824: function too complex, complexity 15, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:509: function too complex, complexity 14, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:566: function too complex, complexity 12, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:730: function too complex, complexity 12, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:864: function too complex, complexity 12, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:255: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:762: function too complex, complexity 11, limit 10
- MarkView/Models/Architecture/ArchitectureScanner.swift:447: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/ArchitectureScanner.swift:864: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/ArchitectureScanner.swift:922: nesting too deep, levels 6, limit 4
- MarkView/Models/Architecture/ArchitectureScanner.swift:290: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/ArchitectureScanner.swift:824: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
