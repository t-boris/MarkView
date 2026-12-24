---
type: feature
id: simplify-qaregressionexporter-swift-19-problems
title: Simplify QARegressionExporter.swift (19 problems)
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

# Simplify QARegressionExporter.swift (19 problems)

## Idea

From the Project Audit.

- MarkView/Models/QA/QARegressionExporter.swift: file too large, lines 1591, limit 500
- MarkView/Models/QA/QARegressionExporter.swift:52: type too large, lines 1382, limit 300
- MarkView/Models/QA/QARegressionExporter.swift:674: function too long, lines 526, limit 50
- MarkView/Models/QA/QARegressionExporter.swift:1414: function too long, lines 168, limit 50
- MarkView/Models/QA/QARegressionExporter.swift:381: function too long, lines 148, limit 50
- MarkView/Models/QA/QARegressionExporter.swift:1277: function too long, lines 119, limit 50
- MarkView/Models/QA/QARegressionExporter.swift:381: function too complex, complexity 26, limit 10
- MarkView/Models/QA/QARegressionExporter.swift:64: function too long, lines 86, limit 50
- MarkView/Models/QA/QARegressionExporter.swift:602: function too long, lines 67, limit 50
- MarkView/Models/QA/QARegressionExporter.swift:161: function too long, lines 54, limit 50
- MarkView/Models/QA/QARegressionExporter.swift:542: function too long, lines 52, limit 50
- MarkView/Models/QA/QARegressionExporter.swift:1414: function too complex, complexity 21, limit 10
- MarkView/Models/QA/QARegressionExporter.swift:542: function too complex, complexity 20, limit 10
- MarkView/Models/QA/QARegressionExporter.swift:64: function too complex, complexity 16, limit 10
- MarkView/Models/QA/QARegressionExporter.swift:602: function too complex, complexity 14, limit 10
- MarkView/Models/QA/QARegressionExporter.swift:346: function too complex, complexity 13, limit 10
- MarkView/Models/QA/QARegressionExporter.swift:161: function too complex, complexity 12, limit 10
- MarkView/Models/QA/QARegressionExporter.swift:1414: too many parameters, parameters 7, limit 5
- MarkView/Models/QA/QARegressionExporter.swift:602: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
