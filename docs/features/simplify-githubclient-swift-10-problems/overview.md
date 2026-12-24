---
type: feature
id: simplify-githubclient-swift-10-problems
title: Simplify GitHubClient.swift (10 problems)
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

# Simplify GitHubClient.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Models/Git/GitHubClient.swift: file too large, lines 1092, limit 500
- MarkView/Models/Git/GitHubClient.swift:935: function too complex, complexity 29, limit 10
- MarkView/Models/Git/GitHubClient.swift:515: type too large, lines 321, limit 300
- MarkView/Models/Git/GitHubClient.swift:935: function too long, lines 69, limit 50
- MarkView/Models/Git/GitHubClient.swift:1031: function too complex, complexity 21, limit 10
- MarkView/Models/Git/GitHubClient.swift:98: function too complex, complexity 15, limit 10
- MarkView/Models/Git/GitHubClient.swift:488: function too complex, complexity 11, limit 10
- MarkView/Models/Git/GitHubClient.swift:98: nesting too deep, levels 5, limit 4
- MarkView/Models/Git/GitHubClient.swift:459: nesting too deep, levels 5, limit 4
- MarkView/Models/Git/GitHubClient.swift:935: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
