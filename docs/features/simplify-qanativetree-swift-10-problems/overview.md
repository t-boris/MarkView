---
type: feature
id: simplify-qanativetree-swift-10-problems
title: Simplify QANativeTree.swift (10 problems)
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

# Simplify QANativeTree.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Models/QA/QANativeTree.swift:333: function too long, lines 150, limit 50
- MarkView/Models/QA/QANativeTree.swift:333: function too complex, complexity 76, limit 10
- MarkView/Models/QA/QANativeTree.swift:92: function too complex, complexity 41, limit 10
- MarkView/Models/QA/QANativeTree.swift: file too large, lines 628, limit 500
- MarkView/Models/QA/QANativeTree.swift:166: function too complex, complexity 20, limit 10
- MarkView/Models/QA/QANativeTree.swift:275: function too complex, complexity 20, limit 10
- MarkView/Models/QA/QANativeTree.swift:221: function too complex, complexity 16, limit 10
- MarkView/Models/QA/QANativeTree.swift:588: function too complex, complexity 14, limit 10
- MarkView/Models/QA/QANativeTree.swift:333: too many parameters, parameters 6, limit 5
- MarkView/Models/QA/QANativeTree.swift:333: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
