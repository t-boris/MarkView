---
type: feature
id: simplify-browserframehosttests-swift-10-problems
title: Simplify BrowserFrameHostTests.swift (10 problems)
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

# Simplify BrowserFrameHostTests.swift (10 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/BrowserFrameHostTests.swift: file too large, lines 510, limit 500
- MarkViewHostedTests/BrowserFrameHostTests.swift:265: function too long, lines 97, limit 50
- MarkViewHostedTests/BrowserFrameHostTests.swift:91: function too long, lines 84, limit 50
- MarkViewHostedTests/BrowserFrameHostTests.swift:178: function too long, lines 67, limit 50
- MarkViewHostedTests/BrowserFrameHostTests.swift:445: function too long, lines 64, limit 50
- MarkViewHostedTests/BrowserFrameHostTests.swift:91: function too complex, complexity 24, limit 10
- MarkViewHostedTests/BrowserFrameHostTests.swift:178: function too complex, complexity 13, limit 10
- MarkViewHostedTests/BrowserFrameHostTests.swift:40: function too complex, complexity 11, limit 10
- MarkViewHostedTests/BrowserFrameHostTests.swift:265: function too complex, complexity 11, limit 10
- MarkViewHostedTests/BrowserFrameHostTests.swift:413: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
