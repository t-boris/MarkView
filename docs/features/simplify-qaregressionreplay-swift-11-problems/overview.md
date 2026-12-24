---
type: feature
id: simplify-qaregressionreplay-swift-11-problems
title: Simplify QARegressionReplay.swift (11 problems)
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

# Simplify QARegressionReplay.swift (11 problems)

## Idea

From the Project Audit.

- MarkView/Models/QA/QARegressionReplay.swift: file too large, lines 1388, limit 500
- MarkView/Models/QA/QARegressionReplay.swift:135: type too large, lines 917, limit 300
- MarkView/Models/QA/QARegressionReplay.swift:1160: function too long, lines 93, limit 50
- MarkView/Models/QA/QARegressionReplay.swift:1303: function too long, lines 76, limit 50
- MarkView/Models/QA/QARegressionReplay.swift:208: function too long, lines 72, limit 50
- MarkView/Models/QA/QARegressionReplay.swift:208: function too complex, complexity 24, limit 10
- MarkView/Models/QA/QARegressionReplay.swift:1303: function too complex, complexity 20, limit 10
- MarkView/Models/QA/QARegressionReplay.swift:1160: function too complex, complexity 15, limit 10
- MarkView/Models/QA/QARegressionReplay.swift:289: function too complex, complexity 13, limit 10
- MarkView/Models/QA/QARegressionReplay.swift:427: function too complex, complexity 13, limit 10
- MarkView/Models/QA/QARegressionReplay.swift:1303: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
