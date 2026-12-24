---
type: feature
id: simplify-auditchangeview-swift-5-problems
title: Simplify AuditChangeView.swift (5 problems)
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

# Simplify AuditChangeView.swift (5 problems)

## Idea

From the Project Audit.

- MarkView/Views/Audit/AuditChangeView.swift:50: nesting too deep, levels 6, limit 4
- MarkView/Views/Audit/AuditChangeView.swift:132: nesting too deep, levels 6, limit 4
- MarkView/Views/Audit/AuditChangeView.swift:11: nesting too deep, levels 5, limit 4
- MarkView/Views/Audit/AuditChangeView.swift:86: nesting too deep, levels 5, limit 4
- MarkView/Views/Audit/AuditChangeView.swift:268: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
