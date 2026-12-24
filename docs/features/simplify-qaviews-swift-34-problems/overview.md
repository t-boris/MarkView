---
type: feature
id: simplify-qaviews-swift-34-problems
title: Simplify QAViews.swift (34 problems)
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

# Simplify QAViews.swift (34 problems)

## Idea

From the Project Audit.

- MarkView/Views/QA/QAViews.swift: file too large, lines 1676, limit 500
- MarkView/Views/QA/QAViews.swift:1310: function too long, lines 101, limit 50
- MarkView/Views/QA/QAViews.swift:1215: nesting too deep, levels 10, limit 4
- MarkView/Views/QA/QAViews.swift:1310: nesting too deep, levels 10, limit 4
- MarkView/Views/QA/QAViews.swift:801: nesting too deep, levels 9, limit 4
- MarkView/Views/QA/QAViews.swift:164: nesting too deep, levels 8, limit 4
- MarkView/Views/QA/QAViews.swift:242: nesting too deep, levels 8, limit 4
- MarkView/Views/QA/QAViews.swift:761: nesting too deep, levels 8, limit 4
- MarkView/Views/QA/QAViews.swift:911: nesting too deep, levels 7, limit 4
- MarkView/Views/QA/QAViews.swift:1424: nesting too deep, levels 7, limit 4
- MarkView/Views/QA/QAViews.swift:600: type too large, lines 438, limit 300
- MarkView/Views/QA/QAViews.swift:164: function too long, lines 76, limit 50
- MarkView/Views/QA/QAViews.swift:801: function too long, lines 56, limit 50
- MarkView/Views/QA/QAViews.swift:242: function too long, lines 54, limit 50
- MarkView/Views/QA/QAViews.swift:319: function too long, lines 53, limit 50
- MarkView/Views/QA/QAViews.swift:1310: function too complex, complexity 24, limit 10
- MarkView/Views/QA/QAViews.swift:680: function too complex, complexity 14, limit 10
- MarkView/Views/QA/QAViews.swift:164: function too complex, complexity 13, limit 10
- MarkView/Views/QA/QAViews.swift:23: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QAViews.swift:543: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QAViews.swift:640: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QAViews.swift:680: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QAViews.swift:950: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QAViews.swift:1105: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QAViews.swift:1162: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QAViews.swift:1489: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QAViews.swift:48: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QAViews.swift:319: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QAViews.swift:416: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QAViews.swift:612: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QAViews.swift:744: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QAViews.swift:1017: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QAViews.swift:1079: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QAViews.swift:1131: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
