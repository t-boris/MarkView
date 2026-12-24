---
type: feature
id: simplify-gitview-swift-20-problems
title: Simplify GitView.swift (20 problems)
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

# Simplify GitView.swift (20 problems)

## Idea

From the Project Audit.

- MarkView/Views/Git/GitView.swift:4: type too large, lines 699, limit 300
- MarkView/Views/Git/GitView.swift:669: nesting too deep, levels 9, limit 4
- MarkView/Views/Git/GitView.swift:815: nesting too deep, levels 8, limit 4
- MarkView/Views/Git/GitView.swift:95: nesting too deep, levels 7, limit 4
- MarkView/Views/Git/GitView.swift:716: nesting too deep, levels 7, limit 4
- MarkView/Views/Git/GitView.swift: file too large, lines 952, limit 500
- MarkView/Views/Git/GitView.swift:404: function too complex, complexity 20, limit 10
- MarkView/Views/Git/GitView.swift:316: function too complex, complexity 19, limit 10
- MarkView/Views/Git/GitView.swift:461: function too complex, complexity 13, limit 10
- MarkView/Views/Git/GitView.swift:274: function too complex, complexity 11, limit 10
- MarkView/Views/Git/GitView.swift:42: too many parameters, parameters 6, limit 5
- MarkView/Views/Git/GitView.swift:54: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitView.swift:235: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitView.swift:316: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitView.swift:644: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitView.swift:865: nesting too deep, levels 6, limit 4
- MarkView/Views/Git/GitView.swift:274: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitView.swift:542: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitView.swift:567: nesting too deep, levels 5, limit 4
- MarkView/Views/Git/GitView.swift:895: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
