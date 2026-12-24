---
type: feature
id: simplify-controlagenttools-swift-5-problems
title: Simplify ControlAgentTools.swift (5 problems)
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

# Simplify ControlAgentTools.swift (5 problems)

## Idea

From the Project Audit.

- MarkView/Models/AgentTools/ControlAgentTools.swift:12: type too large, lines 316, limit 300
- MarkView/Models/AgentTools/ControlAgentTools.swift:68: function too long, lines 58, limit 50
- MarkView/Models/AgentTools/ControlAgentTools.swift:180: function too complex, complexity 12, limit 10
- MarkView/Models/AgentTools/ControlAgentTools.swift:277: function too complex, complexity 11, limit 10
- MarkView/Models/AgentTools/ControlAgentTools.swift:180: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
