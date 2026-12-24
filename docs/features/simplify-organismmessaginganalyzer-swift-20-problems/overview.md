---
type: feature
id: simplify-organismmessaginganalyzer-swift-20-problems
title: Simplify OrganismMessagingAnalyzer.swift (20 problems)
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

# Simplify OrganismMessagingAnalyzer.swift (20 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:207: function too long, lines 169, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:207: function too complex, complexity 65, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:485: function too complex, complexity 53, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:603: function too complex, complexity 33, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:85: too many parameters, parameters 12, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:485: nesting too deep, levels 9, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift: file too large, lines 822, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:150: type too large, lines 587, limit 300
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:485: function too long, lines 88, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:643: function too complex, complexity 24, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:759: function too complex, complexity 21, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:720: function too complex, complexity 16, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:417: function too complex, complexity 14, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:23: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:126: too many parameters, parameters 7, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:207: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:417: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:463: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:643: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/OrganismMessagingAnalyzer.swift:759: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
