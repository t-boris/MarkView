---
type: feature
id: simplify-projecttoolrunner-swift-11-problems
title: Simplify ProjectToolRunner.swift (11 problems)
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

# Simplify ProjectToolRunner.swift (11 problems)

## Idea

From the Project Audit.

- MarkView/Models/AgentTools/ProjectToolRunner.swift:122: function too complex, complexity 38, limit 10
- MarkView/Models/AgentTools/ProjectToolRunner.swift: file too large, lines 628, limit 500
- MarkView/Models/AgentTools/ProjectToolRunner.swift:8: type too large, lines 566, limit 300
- MarkView/Models/AgentTools/ProjectToolRunner.swift:377: function too long, lines 72, limit 50
- MarkView/Models/AgentTools/ProjectToolRunner.swift:122: function too long, lines 64, limit 50
- MarkView/Models/AgentTools/ProjectToolRunner.swift:377: function too complex, complexity 21, limit 10
- MarkView/Models/AgentTools/ProjectToolRunner.swift:279: function too complex, complexity 18, limit 10
- MarkView/Models/AgentTools/ProjectToolRunner.swift:9: function too complex, complexity 14, limit 10
- MarkView/Models/AgentTools/ProjectToolRunner.swift:462: function too complex, complexity 14, limit 10
- MarkView/Models/AgentTools/ProjectToolRunner.swift:52: function too complex, complexity 13, limit 10
- MarkView/Models/AgentTools/ProjectToolRunner.swift:279: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
