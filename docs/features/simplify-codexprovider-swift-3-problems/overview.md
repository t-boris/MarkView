---
type: feature
id: simplify-codexprovider-swift-3-problems
title: Simplify CodexProvider.swift (3 problems)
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

# Simplify CodexProvider.swift (3 problems)

## Idea

From the Project Audit.

- MarkView/Models/AI/Providers/CodexProvider.swift: file too large, lines 548, limit 500
- MarkView/Models/AI/Providers/CodexProvider.swift:360: function too complex, complexity 16, limit 10
- MarkView/Models/AI/Providers/CodexProvider.swift: complex file that changes often, 15 changes in 12 months, complexity 121

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
