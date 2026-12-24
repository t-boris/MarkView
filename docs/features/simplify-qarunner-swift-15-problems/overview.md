---
type: feature
id: simplify-qarunner-swift-15-problems
title: Simplify QARunner.swift (15 problems)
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

# Simplify QARunner.swift (15 problems)

## Idea

From the Project Audit.

- MarkView/Models/QA/QARunner.swift:189: type too large, lines 628, limit 300
- MarkView/Models/QA/QARunner.swift:348: function too long, lines 199, limit 50
- MarkView/Models/QA/QARunner.swift:348: function too complex, complexity 72, limit 10
- MarkView/Models/QA/QARunner.swift:582: function too complex, complexity 40, limit 10
- MarkView/Models/QA/QARunner.swift:254: too many parameters, parameters 12, limit 5
- MarkView/Models/QA/QARunner.swift:582: too many parameters, parameters 9, limit 5
- MarkView/Models/QA/QARunner.swift: file too large, lines 911, limit 500
- MarkView/Models/QA/QARunner.swift:735: function too long, lines 95, limit 50
- MarkView/Models/QA/QARunner.swift:582: function too long, lines 93, limit 50
- MarkView/Models/QA/QARunner.swift:735: function too complex, complexity 24, limit 10
- MarkView/Models/QA/QARunner.swift:684: function too complex, complexity 15, limit 10
- MarkView/Models/QA/QARunner.swift:735: too many parameters, parameters 8, limit 5
- MarkView/Models/QA/QARunner.swift:348: nesting too deep, levels 6, limit 4
- MarkView/Models/QA/QARunner.swift:561: too many parameters, parameters 6, limit 5
- MarkView/Models/QA/QARunner.swift:582: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
