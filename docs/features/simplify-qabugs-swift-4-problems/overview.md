---
type: feature
id: simplify-qabugs-swift-4-problems
title: Simplify QABugs.swift (4 problems)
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

# Simplify QABugs.swift (4 problems)

## Idea

From the Project Audit.

- MarkView/Models/QA/QABugs.swift: file too large, lines 528, limit 500
- MarkView/Models/QA/QABugs.swift:68: type too large, lines 374, limit 300
- MarkView/Models/QA/QABugs.swift:183: function too complex, complexity 11, limit 10
- MarkView/Models/QA/QABugs.swift:86: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
