---
type: feature
id: simplify-assistantmcp-swift-8-problems
title: Simplify AssistantMCP.swift (8 problems)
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

# Simplify AssistantMCP.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Models/AI/Providers/AssistantMCP.swift:426: function too complex, complexity 27, limit 10
- MarkView/Models/AI/Providers/AssistantMCP.swift:426: function too long, lines 62, limit 50
- MarkView/Models/AI/Providers/AssistantMCP.swift:301: function too complex, complexity 16, limit 10
- MarkView/Models/AI/Providers/AssistantMCP.swift:402: function too complex, complexity 11, limit 10
- MarkView/Models/AI/Providers/AssistantMCP.swift:84: too many parameters, parameters 7, limit 5
- MarkView/Models/AI/Providers/AssistantMCP.swift:271: nesting too deep, levels 5, limit 4
- MarkView/Models/AI/Providers/AssistantMCP.swift:301: nesting too deep, levels 5, limit 4
- MarkView/Models/AI/Providers/AssistantMCP.swift:426: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
