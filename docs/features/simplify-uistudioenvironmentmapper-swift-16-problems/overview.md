---
type: feature
id: simplify-uistudioenvironmentmapper-swift-16-problems
title: Simplify UIStudioEnvironmentMapper.swift (16 problems)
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

# Simplify UIStudioEnvironmentMapper.swift (16 problems)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:479: function too complex, complexity 27, limit 10
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:549: function too complex, complexity 26, limit 10
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:801: nesting too deep, levels 7, limit 4
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift: file too large, lines 903, limit 500
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:280: type too large, lines 535, limit 300
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:549: function too long, lines 77, limit 50
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:801: function too long, lines 69, limit 50
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:658: function too long, lines 65, limit 50
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:479: function too long, lines 62, limit 50
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:155: function too long, lines 53, limit 50
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:801: function too complex, complexity 21, limit 10
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:155: function too complex, complexity 12, limit 10
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:658: function too complex, complexity 12, limit 10
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:887: too many parameters, parameters 6, limit 5
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:631: nesting too deep, levels 5, limit 4
- MarkView/Models/UIStudio/UIStudioEnvironmentMapper.swift:872: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
