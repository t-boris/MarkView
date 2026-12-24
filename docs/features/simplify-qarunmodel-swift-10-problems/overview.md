---
type: feature
id: simplify-qarunmodel-swift-10-problems
title: Simplify QARunModel.swift (10 problems)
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

# Simplify QARunModel.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Models/QA/QARunModel.swift:19: type too large, lines 610, limit 300
- MarkView/Models/QA/QARunModel.swift:556: too many parameters, parameters 10, limit 5
- MarkView/Models/QA/QARunModel.swift: file too large, lines 766, limit 500
- MarkView/Models/QA/QARunModel.swift:273: function too long, lines 77, limit 50
- MarkView/Models/QA/QARunModel.swift:273: function too complex, complexity 19, limit 10
- MarkView/Models/QA/QARunModel.swift:446: function too complex, complexity 15, limit 10
- MarkView/Models/QA/QARunModel.swift:594: function too complex, complexity 15, limit 10
- MarkView/Models/QA/QARunModel.swift: complex file that changes often, 14 changes in 12 months, complexity 148
- MarkView/Models/QA/QARunModel.swift:273: too many parameters, parameters 6, limit 5
- MarkView/Models/QA/QARunModel.swift:273: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
