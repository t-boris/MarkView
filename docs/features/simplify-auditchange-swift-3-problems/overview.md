---
type: feature
id: simplify-auditchange-swift-3-problems
title: Simplify AuditChange.swift (3 problems)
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

# Simplify AuditChange.swift (3 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/AuditChange.swift:93: too many parameters, parameters 11, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/AuditChange.swift:152: function too complex, complexity 14, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditChange.swift:236: function too complex, complexity 11, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
