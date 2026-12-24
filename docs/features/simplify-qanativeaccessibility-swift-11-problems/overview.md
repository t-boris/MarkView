---
type: feature
id: simplify-qanativeaccessibility-swift-11-problems
title: Simplify QANativeAccessibility.swift (11 problems)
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

# Simplify QANativeAccessibility.swift (11 problems)

## Idea

From the Project Audit.

- MarkView/Models/QA/QANativeAccessibility.swift: file too large, lines 652, limit 500
- MarkView/Models/QA/QANativeAccessibility.swift:13: type too large, lines 538, limit 300
- MarkView/Models/QA/QANativeAccessibility.swift:195: function too long, lines 60, limit 50
- MarkView/Models/QA/QANativeAccessibility.swift:195: function too complex, complexity 14, limit 10
- MarkView/Models/QA/QANativeAccessibility.swift:453: function too complex, complexity 14, limit 10
- MarkView/Models/QA/QANativeAccessibility.swift:394: function too complex, complexity 13, limit 10
- MarkView/Models/QA/QANativeAccessibility.swift:257: function too complex, complexity 12, limit 10
- MarkView/Models/QA/QANativeAccessibility.swift:274: nesting too deep, levels 5, limit 4
- MarkView/Models/QA/QANativeAccessibility.swift:313: nesting too deep, levels 5, limit 4
- MarkView/Models/QA/QANativeAccessibility.swift:394: nesting too deep, levels 5, limit 4
- MarkView/Models/QA/QANativeAccessibility.swift:565: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
