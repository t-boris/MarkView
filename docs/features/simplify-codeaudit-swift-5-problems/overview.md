---
type: feature
id: simplify-codeaudit-swift-5-problems
title: Simplify CodeAudit.swift (5 problems)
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

# Simplify CodeAudit.swift (5 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/CodeAudit.swift:281: function too complex, complexity 29, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/CodeAudit.swift:233: function too complex, complexity 21, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/CodeAudit.swift:89: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/CodeAudit.swift:45: too many parameters, parameters 6, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/CodeAudit.swift:233: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
