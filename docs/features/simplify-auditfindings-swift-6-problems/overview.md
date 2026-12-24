---
type: feature
id: simplify-auditfindings-swift-6-problems
title: Simplify AuditFindings.swift (6 problems)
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

# Simplify AuditFindings.swift (6 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/AuditFindings.swift:124: too many parameters, parameters 14, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/AuditFindings.swift:31: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditFindings.swift:48: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditFindings.swift:190: too many parameters, parameters 8, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/AuditFindings.swift:251: too many parameters, parameters 6, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/AuditFindings.swift:296: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
