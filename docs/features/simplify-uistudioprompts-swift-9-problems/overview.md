---
type: feature
id: simplify-uistudioprompts-swift-9-problems
title: Simplify UIStudioPrompts.swift (9 problems)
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

# Simplify UIStudioPrompts.swift (9 problems)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioPrompts.swift:32: type too large, lines 652, limit 300
- MarkView/Models/UIStudio/UIStudioPrompts.swift:582: function too complex, complexity 26, limit 10
- MarkView/Models/UIStudio/UIStudioPrompts.swift:738: too many parameters, parameters 16, limit 5
- MarkView/Models/UIStudio/UIStudioPrompts.swift: file too large, lines 761, limit 500
- MarkView/Models/UIStudio/UIStudioPrompts.swift:260: function too long, lines 67, limit 50
- MarkView/Models/UIStudio/UIStudioPrompts.swift:582: function too long, lines 64, limit 50
- MarkView/Models/UIStudio/UIStudioPrompts.swift:260: function too complex, complexity 24, limit 10
- MarkView/Models/UIStudio/UIStudioPrompts.swift:676: function too complex, complexity 23, limit 10
- MarkView/Models/UIStudio/UIStudioPrompts.swift:260: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
