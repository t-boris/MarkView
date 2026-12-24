---
type: feature
id: simplify-codeexplainer-swift-8-problems
title: Simplify CodeExplainer.swift (8 problems)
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

# Simplify CodeExplainer.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/CodeExplainer.swift:293: function too long, lines 58, limit 50
- MarkView/Models/Architecture/CodeExplainer.swift:208: function too long, lines 57, limit 50
- MarkView/Models/Architecture/CodeExplainer.swift:17: function too long, lines 52, limit 50
- MarkView/Models/Architecture/CodeExplainer.swift:293: function too complex, complexity 14, limit 10
- MarkView/Models/Architecture/CodeExplainer.swift:208: function too complex, complexity 12, limit 10
- MarkView/Models/Architecture/CodeExplainer.swift:293: too many parameters, parameters 6, limit 5
- MarkView/Models/Architecture/CodeExplainer.swift:208: nesting too deep, levels 5, limit 4
- MarkView/Models/Architecture/CodeExplainer.swift:293: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
