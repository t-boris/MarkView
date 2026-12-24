---
type: feature
id: simplify-researchdocument-swift-12-problems
title: Simplify ResearchDocument.swift (12 problems)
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

# Simplify ResearchDocument.swift (12 problems)

## Idea

From the Project Audit.

- MarkView/Models/Research/ResearchDocument.swift: file too large, lines 877, limit 500
- MarkView/Models/Research/ResearchDocument.swift:12: type too large, lines 518, limit 300
- MarkView/Models/Research/ResearchDocument.swift:698: function too long, lines 70, limit 50
- MarkView/Models/Research/ResearchDocument.swift:775: function too long, lines 62, limit 50
- MarkView/Models/Research/ResearchDocument.swift:698: function too complex, complexity 18, limit 10
- MarkView/Models/Research/ResearchDocument.swift:573: function too complex, complexity 16, limit 10
- MarkView/Models/Research/ResearchDocument.swift:472: function too complex, complexity 14, limit 10
- MarkView/Models/Research/ResearchDocument.swift:775: function too complex, complexity 14, limit 10
- MarkView/Models/Research/ResearchDocument.swift:151: function too complex, complexity 11, limit 10
- MarkView/Models/Research/ResearchDocument.swift:775: too many parameters, parameters 7, limit 5
- MarkView/Models/Research/ResearchDocument.swift:775: nesting too deep, levels 6, limit 4
- MarkView/Models/Research/ResearchDocument.swift:698: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
