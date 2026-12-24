---
type: feature
id: simplify-qaregressiontest-swift-13-problems
title: Simplify QARegressionTest.swift (13 problems)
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

# Simplify QARegressionTest.swift (13 problems)

## Idea

From the Project Audit.

- MarkView/Models/QA/QARegressionTest.swift: file too large, lines 931, limit 500
- MarkView/Models/QA/QARegressionTest.swift:508: type too large, lines 381, limit 300
- MarkView/Models/QA/QARegressionTest.swift:747: function too long, lines 70, limit 50
- MarkView/Models/QA/QARegressionTest.swift:825: function too long, lines 58, limit 50
- MarkView/Models/QA/QARegressionTest.swift:747: function too complex, complexity 18, limit 10
- MarkView/Models/QA/QARegressionTest.swift:825: function too complex, complexity 18, limit 10
- MarkView/Models/QA/QARegressionTest.swift:25: function too complex, complexity 13, limit 10
- MarkView/Models/QA/QARegressionTest.swift:95: function too complex, complexity 13, limit 10
- MarkView/Models/QA/QARegressionTest.swift:112: function too complex, complexity 13, limit 10
- MarkView/Models/QA/QARegressionTest.swift:67: function too complex, complexity 11, limit 10
- MarkView/Models/QA/QARegressionTest.swift:383: too many parameters, parameters 7, limit 5
- MarkView/Models/QA/QARegressionTest.swift:407: too many parameters, parameters 6, limit 5
- MarkView/Models/QA/QARegressionTest.swift:887: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
