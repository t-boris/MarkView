---
type: feature
id: simplify-browsersession-swift-4-problems
title: Simplify BrowserSession.swift (4 problems)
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

# Simplify BrowserSession.swift (4 problems)

## Idea

From the Project Audit.

- MarkView/Models/Browser/BrowserSession.swift: file too large, lines 866, limit 500
- MarkView/Models/Browser/BrowserSession.swift:22: type too large, lines 415, limit 300
- MarkView/Models/Browser/BrowserSession.swift:253: function too long, lines 61, limit 50
- MarkView/Models/Browser/BrowserSession.swift: complex file that changes often, 13 changes in 12 months, complexity 174

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
