---
type: feature
id: simplify-workspaceappearancehosttests-swift-18-problems
title: Simplify WorkspaceAppearanceHostTests.swift (18 problems)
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

# Simplify WorkspaceAppearanceHostTests.swift (18 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift: file too large, lines 2253, limit 500
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:1553: type too large, lines 625, limit 300
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:1554: function too long, lines 623, limit 50
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:845: function too long, lines 367, limit 50
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:289: function too long, lines 228, limit 50
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:607: function too long, lines 208, limit 50
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:10: function too long, lines 193, limit 50
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:1346: function too long, lines 171, limit 50
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:845: function too complex, complexity 100, limit 10
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:1554: function too complex, complexity 89, limit 10
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:607: function too complex, complexity 74, limit 10
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:289: function too complex, complexity 41, limit 10
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:10: function too complex, complexity 40, limit 10
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:1254: function too complex, complexity 36, limit 10
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:1254: function too long, lines 78, limit 50
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:1346: function too complex, complexity 12, limit 10
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:1554: nesting too deep, levels 6, limit 4
- MarkViewHostedTests/WorkspaceAppearanceHostTests.swift:845: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
