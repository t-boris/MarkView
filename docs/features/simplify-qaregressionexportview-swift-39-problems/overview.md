---
type: feature
id: simplify-qaregressionexportview-swift-39-problems
title: Simplify QARegressionExportView.swift (39 problems)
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

# Simplify QARegressionExportView.swift (39 problems)

## Idea

From the Project Audit.

- MarkView/Views/QA/QARegressionExportView.swift: file too large, lines 1713, limit 500
- MarkView/Views/QA/QARegressionExportView.swift:42: type too large, lines 1010, limit 300
- MarkView/Views/QA/QARegressionExportView.swift:1376: function too long, lines 105, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:1593: function too long, lines 105, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:717: nesting too deep, levels 8, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:341: nesting too deep, levels 7, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:435: nesting too deep, levels 7, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1295: nesting too deep, levels 7, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1345: nesting too deep, levels 7, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1482: nesting too deep, levels 7, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1148: type too large, lines 412, limit 300
- MarkView/Views/QA/QARegressionExportView.swift:515: function too long, lines 98, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:1482: function too long, lines 82, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:435: function too long, lines 76, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:1189: function too long, lines 75, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:873: function too long, lines 70, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:717: function too long, lines 67, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:270: function too long, lines 66, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:161: function too long, lines 62, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:648: function too long, lines 59, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:341: function too long, lines 51, limit 50
- MarkView/Views/QA/QARegressionExportView.swift:1376: function too complex, complexity 12, limit 10
- MarkView/Views/QA/QARegressionExportView.swift:15: too many parameters, parameters 8, limit 5
- MarkView/Views/QA/QARegressionExportView.swift:161: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:270: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:515: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:648: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1272: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1376: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1593: nesting too deep, levels 6, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:64: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:91: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:228: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:403: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:615: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:790: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:873: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1053: nesting too deep, levels 5, limit 4
- MarkView/Views/QA/QARegressionExportView.swift:1189: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
