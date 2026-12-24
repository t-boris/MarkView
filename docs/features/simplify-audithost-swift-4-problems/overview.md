---
type: feature
id: simplify-audithost-swift-4-problems
title: Simplify AuditHost.swift (4 problems)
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

# Simplify AuditHost.swift (4 problems)

## Idea

From the Project Audit.

- MarkView/Models/Audit/AuditHost.swift: file too large, lines 779, limit 500
- MarkView/Models/Audit/AuditHost.swift:14: type too large, lines 598, limit 300
- MarkView/Models/Audit/AuditHost.swift:252: function too complex, complexity 12, limit 10
- MarkView/Models/Audit/AuditHost.swift:663: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
