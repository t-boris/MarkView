---
type: feature
id: simplify-webapppreview-swift-10-problems
title: Simplify WebAppPreview.swift (10 problems)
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

# Simplify WebAppPreview.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Models/Browser/WebAppPreview.swift: file too large, lines 796, limit 500
- MarkView/Models/Browser/WebAppPreview.swift:52: type too large, lines 593, limit 300
- MarkView/Models/Browser/WebAppPreview.swift:543: function too complex, complexity 20, limit 10
- MarkView/Models/Browser/WebAppPreview.swift:461: function too complex, complexity 15, limit 10
- MarkView/Models/Browser/WebAppPreview.swift:245: function too complex, complexity 13, limit 10
- MarkView/Models/Browser/WebAppPreview.swift:190: function too complex, complexity 12, limit 10
- MarkView/Models/Browser/WebAppPreview.swift:408: too many parameters, parameters 6, limit 5
- MarkView/Models/Browser/WebAppPreview.swift:136: nesting too deep, levels 5, limit 4
- MarkView/Models/Browser/WebAppPreview.swift:163: nesting too deep, levels 5, limit 4
- MarkView/Models/Browser/WebAppPreview.swift:641: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
