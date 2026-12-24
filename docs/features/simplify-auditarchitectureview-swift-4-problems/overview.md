---
type: feature
id: simplify-auditarchitectureview-swift-4-problems
title: Simplify AuditArchitectureView.swift (4 problems)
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

# Simplify AuditArchitectureView.swift (4 problems)

## Idea

From the Project Audit.

- MarkView/Views/Audit/AuditArchitectureView.swift:21: nesting too deep, levels 7, limit 4
- MarkView/Views/Audit/AuditArchitectureView.swift:222: nesting too deep, levels 7, limit 4
- MarkView/Views/Audit/AuditArchitectureView.swift:152: function too complex, complexity 13, limit 10
- MarkView/Views/Audit/AuditArchitectureView.swift:90: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
