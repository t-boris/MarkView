---
type: feature
id: simplify-githubstore-swift-4-problems
title: Simplify GitHubStore.swift (4 problems)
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

# Simplify GitHubStore.swift (4 problems)

## Idea

From the Project Audit.

- MarkView/Models/Git/GitHubStore.swift: file too large, lines 709, limit 500
- MarkView/Models/Git/GitHubStore.swift:34: type too large, lines 318, limit 300
- MarkView/Models/Git/GitHubStore.swift:468: nesting too deep, levels 5, limit 4
- MarkView/Models/Git/GitHubStore.swift:561: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
