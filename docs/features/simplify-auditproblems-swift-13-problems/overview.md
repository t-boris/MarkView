---
type: feature
id: simplify-auditproblems-swift-13-problems
title: Simplify AuditProblems.swift (13 problems)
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

# Simplify AuditProblems.swift (13 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:184: too many parameters, parameters 9, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift: file too large, lines 707, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:248: type too large, lines 330, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:261: function too long, lines 61, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:538: function too long, lines 51, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:538: function too complex, complexity 25, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:261: function too complex, complexity 18, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:38: function too complex, complexity 15, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:58: function too complex, complexity 15, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:488: function too complex, complexity 15, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:346: function too complex, complexity 13, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:467: function too complex, complexity 11, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditProblems.swift:644: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
