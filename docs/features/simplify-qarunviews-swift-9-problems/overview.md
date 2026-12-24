---
type: feature
id: simplify-qarunviews-swift-9-problems
title: Simplify QARunViews.swift (9 problems)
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

# Simplify QARunViews.swift (9 problems)

## Idea

From the Project Audit.

- MarkView/Views/QA/QARunViews.swift:136: nesting too deep, levels 8, limit 4
- MarkView/Views/QA/QARunViews.swift:203: nesting too deep, levels 8, limit 4
- MarkView/Views/QA/QARunViews.swift:275: nesting too deep, levels 8, limit 4
- MarkView/Views/QA/QARunViews.swift:55: nesting too deep, levels 7, limit 4
- MarkView/Views/QA/QARunViews.swift:8: type too large, lines 314, limit 300
- MarkView/Views/QA/QARunViews.swift:82: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QARunViews.swift:181: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARunViews.swift:306: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARunViews.swift:318: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
