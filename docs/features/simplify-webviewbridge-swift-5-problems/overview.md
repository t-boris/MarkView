---
type: feature
id: simplify-webviewbridge-swift-5-problems
title: Simplify WebViewBridge.swift (5 problems)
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

# Simplify WebViewBridge.swift (5 problems)

## Idea

From the Project Audit.

- MarkView/Bridge/WebViewBridge.swift:28: function too long, lines 117, limit 50
- MarkView/Bridge/WebViewBridge.swift: complex file that changes often, 43 changes in 12 months, complexity 107
- MarkView/Bridge/WebViewBridge.swift:28: function too complex, complexity 31, limit 10
- MarkView/Bridge/WebViewBridge.swift:14: type too large, lines 310, limit 300
- MarkView/Bridge/WebViewBridge.swift:252: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
