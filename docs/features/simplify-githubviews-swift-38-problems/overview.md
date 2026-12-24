---
type: feature
id: simplify-githubviews-swift-38-problems
title: Simplify GitHubViews.swift (38 problems)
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

# Simplify GitHubViews.swift (38 problems)

## Idea

From the Project Audit.

- MarkView/Views/Git/GitHubViews.swift: file too large, lines 1834, limit 500
- MarkView/Views/Git/GitHubViews.swift:730: nesting too deep, levels 9, limit 4
- MarkView/Views/Git/GitHubViews.swift:1004: nesting too deep, levels 8, limit 4
- MarkView/Views/Git/GitHubViews.swift:670: nesting too deep, levels 7, limit 4
- MarkView/Views/Git/GitHubViews.swift:1068: nesting too deep, levels 7, limit 4
- MarkView/Views/Git/GitHubViews.swift:1094: nesting too deep, levels 7, limit 4
- MarkView/Views/Git/GitHubViews.swift:1388: function too long, lines 66, limit 50
- MarkView/Views/Git/GitHubViews.swift:256: function too long, lines 60, limit 50
- MarkView/Views/Git/GitHubViews.swift:536: function too long, lines 53, limit 50
- MarkView/Views/Git/GitHubViews.swift:335: function too long, lines 52, limit 50
- MarkView/Views/Git/GitHubViews.swift:1744: function too long, lines 52, limit 50
- MarkView/Views/Git/GitHubViews.swift:1134: function too complex, complexity 18, limit 10
- MarkView/Views/Git/GitHubViews.swift:256: function too complex, complexity 14, limit 10
- MarkView/Views/Git/GitHubViews.swift:1744: function too complex, complexity 13, limit 10
- MarkView/Views/Git/GitHubViews.swift:1697: function too complex, complexity 12, limit 10
- MarkView/Views/Git/GitHubViews.swift:842: function too complex, complexity 11, limit 10
- MarkView/Views/Git/GitHubViews.swift:165: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:256: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:335: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:536: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:775: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:1296: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:1388: too many parameters, parameters 6, limit 5
- MarkView/Views/Git/GitHubViews.swift:1510: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:1697: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:1744: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitHubViews.swift:41: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:394: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:590: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:614: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:884: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:1134: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:1216: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:1260: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:1276: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:1599: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:1798: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitHubViews.swift:1812: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
