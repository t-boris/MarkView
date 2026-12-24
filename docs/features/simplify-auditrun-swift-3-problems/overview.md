---
type: feature
id: simplify-auditrun-swift-3-problems
title: Simplify AuditRun.swift (3 problems)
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

# Simplify AuditRun.swift (3 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/AuditRun.swift:245: function too complex, complexity 15, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditRun.swift:147: too many parameters, parameters 8, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/AuditRun.swift:60: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
