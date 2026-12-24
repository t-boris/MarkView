---
type: feature
id: simplify-uistudiosessionhosttests-swift-44-problems
title: Simplify UIStudioSessionHostTests.swift (44 problems)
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

# Simplify UIStudioSessionHostTests.swift (44 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/UIStudioSessionHostTests.swift: file too large, lines 4455, limit 500
- MarkViewHostedTests/UIStudioSessionHostTests.swift:231: function too long, lines 616, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1090: function too long, lines 325, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1992: function too long, lines 213, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3433: function too long, lines 174, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:929: function too long, lines 141, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2786: function too long, lines 139, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3626: function too long, lines 134, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3920: function too long, lines 129, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3259: function too long, lines 128, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2649: function too long, lines 116, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:4228: function too long, lines 113, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:231: function too complex, complexity 112, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1476: function too long, lines 111, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2932: function too long, lines 111, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1090: function too complex, complexity 101, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1992: function too complex, complexity 76, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1476: function too complex, complexity 50, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:929: function too complex, complexity 47, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3433: function too complex, complexity 40, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3259: function too complex, complexity 38, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2649: function too complex, complexity 30, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3920: function too complex, complexity 27, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2932: function too complex, complexity 26, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3626: function too complex, complexity 26, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:71: too many parameters, parameters 9, limit 5
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1600: function too long, lines 95, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2306: function too long, lines 77, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3145: function too long, lines 66, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3057: function too long, lines 64, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2565: function too long, lines 57, limit 50
- MarkViewHostedTests/UIStudioSessionHostTests.swift:4228: function too complex, complexity 25, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1600: function too complex, complexity 22, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2786: function too complex, complexity 22, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2306: function too complex, complexity 17, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2480: function too complex, complexity 17, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1447: function too complex, complexity 15, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:2565: function too complex, complexity 14, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3145: function too complex, complexity 14, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:4359: function too complex, complexity 13, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3869: function too complex, complexity 12, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:3816: function too complex, complexity 11, limit 10
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1090: too many parameters, parameters 6, limit 5
- MarkViewHostedTests/UIStudioSessionHostTests.swift:1600: too many parameters, parameters 6, limit 5

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
