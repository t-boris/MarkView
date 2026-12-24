---
type: feature
id: simplify-terminalsession-swift-7-problems
title: Simplify TerminalSession.swift (7 problems)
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

# Simplify TerminalSession.swift (7 problems)

## Idea

From the Project Audit.

- MarkView/Models/Terminal/TerminalSession.swift:152: too many parameters, parameters 9, limit 5
- MarkView/Models/Terminal/TerminalSession.swift: file too large, lines 773, limit 500
- MarkView/Models/Terminal/TerminalSession.swift:48: type too large, lines 557, limit 300
- MarkView/Models/Terminal/TerminalSession.swift:322: function too long, lines 89, limit 50
- MarkView/Models/Terminal/TerminalSession.swift: complex file that changes often, 21 changes in 12 months, complexity 161
- MarkView/Models/Terminal/TerminalSession.swift:322: function too complex, complexity 18, limit 10
- MarkView/Models/Terminal/TerminalSession.swift:226: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
