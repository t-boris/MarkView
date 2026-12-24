---
type: feature
id: simplify-uistudiochannels-swift-22-problems
title: Simplify UIStudioChannels.swift (22 problems)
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

# Simplify UIStudioChannels.swift (22 problems)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioChannels.swift: file too large, lines 1236, limit 500
- MarkView/Models/UIStudio/UIStudioChannels.swift:387: type too large, lines 679, limit 300
- MarkView/Models/UIStudio/UIStudioChannels.swift:1173: function too complex, complexity 32, limit 10
- MarkView/Models/UIStudio/UIStudioChannels.swift:932: function too complex, complexity 29, limit 10
- MarkView/Models/UIStudio/UIStudioChannels.swift:932: function too long, lines 80, limit 50
- MarkView/Models/UIStudio/UIStudioChannels.swift:1065: function too long, lines 64, limit 50
- MarkView/Models/UIStudio/UIStudioChannels.swift:1173: function too long, lines 63, limit 50
- MarkView/Models/UIStudio/UIStudioChannels.swift:803: function too long, lines 52, limit 50
- MarkView/Models/UIStudio/UIStudioChannels.swift:1065: function too complex, complexity 22, limit 10
- MarkView/Models/UIStudio/UIStudioChannels.swift:803: function too complex, complexity 17, limit 10
- MarkView/Models/UIStudio/UIStudioChannels.swift:860: function too complex, complexity 13, limit 10
- MarkView/Models/UIStudio/UIStudioChannels.swift:454: function too complex, complexity 12, limit 10
- MarkView/Models/UIStudio/UIStudioChannels.swift:745: function too complex, complexity 11, limit 10
- MarkView/Models/UIStudio/UIStudioChannels.swift:1020: function too complex, complexity 11, limit 10
- MarkView/Models/UIStudio/UIStudioChannels.swift:454: too many parameters, parameters 7, limit 5
- MarkView/Models/UIStudio/UIStudioChannels.swift:494: too many parameters, parameters 6, limit 5
- MarkView/Models/UIStudio/UIStudioChannels.swift:656: too many parameters, parameters 6, limit 5
- MarkView/Models/UIStudio/UIStudioChannels.swift:923: too many parameters, parameters 6, limit 5
- MarkView/Models/UIStudio/UIStudioChannels.swift:1065: nesting too deep, levels 6, limit 4
- MarkView/Models/UIStudio/UIStudioChannels.swift:317: nesting too deep, levels 5, limit 4
- MarkView/Models/UIStudio/UIStudioChannels.swift:702: nesting too deep, levels 5, limit 4
- MarkView/Models/UIStudio/UIStudioChannels.swift:745: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
