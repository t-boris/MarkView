---
type: feature
id: simplify-prototypeprompts-swift-9-problems
title: Simplify PrototypePrompts.swift (9 problems)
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

# Simplify PrototypePrompts.swift (9 problems)

## Idea

From the Project Audit.

- MarkView/Models/Prototype/PrototypePrompts.swift:562: too many parameters, parameters 12, limit 5
- MarkView/Models/Prototype/PrototypePrompts.swift:430: too many parameters, parameters 9, limit 5
- MarkView/Models/Prototype/PrototypePrompts.swift: file too large, lines 756, limit 500
- MarkView/Models/Prototype/PrototypePrompts.swift:8: type too large, lines 546, limit 300
- MarkView/Models/Prototype/PrototypePrompts.swift:430: function too long, lines 71, limit 50
- MarkView/Models/Prototype/PrototypePrompts.swift:562: function too long, lines 58, limit 50
- MarkView/Models/Prototype/PrototypePrompts.swift:430: function too complex, complexity 19, limit 10
- MarkView/Models/Prototype/PrototypePrompts.swift:562: function too complex, complexity 14, limit 10
- MarkView/Models/Prototype/PrototypePrompts.swift:522: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
