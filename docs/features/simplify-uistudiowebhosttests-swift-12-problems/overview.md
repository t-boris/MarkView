---
type: feature
id: simplify-uistudiowebhosttests-swift-12-problems
title: Simplify UIStudioWebHostTests.swift (12 problems)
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

# Simplify UIStudioWebHostTests.swift (12 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/UIStudioWebHostTests.swift: file too large, lines 1672, limit 500
- MarkViewHostedTests/UIStudioWebHostTests.swift:887: function too long, lines 272, limit 50
- MarkViewHostedTests/UIStudioWebHostTests.swift:332: function too long, lines 228, limit 50
- MarkViewHostedTests/UIStudioWebHostTests.swift:1465: function too long, lines 193, limit 50
- MarkViewHostedTests/UIStudioWebHostTests.swift:1249: function too long, lines 192, limit 50
- MarkViewHostedTests/UIStudioWebHostTests.swift:605: function too long, lines 148, limit 50
- MarkViewHostedTests/UIStudioWebHostTests.swift:887: function too complex, complexity 24, limit 10
- MarkViewHostedTests/UIStudioWebHostTests.swift:1465: function too complex, complexity 23, limit 10
- MarkViewHostedTests/UIStudioWebHostTests.swift:332: function too complex, complexity 17, limit 10
- MarkViewHostedTests/UIStudioWebHostTests.swift:228: function too complex, complexity 11, limit 10
- MarkViewHostedTests/UIStudioWebHostTests.swift:156: too many parameters, parameters 8, limit 5
- MarkViewHostedTests/UIStudioWebHostTests.swift:68: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
