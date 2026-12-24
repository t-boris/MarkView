---
type: feature
id: simplify-commandpolicy-swift-5-problems
title: Simplify CommandPolicy.swift (5 problems)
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

# Simplify CommandPolicy.swift (5 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/CommandPolicy.swift:127: function too long, lines 149, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/CommandPolicy.swift:127: function too complex, complexity 124, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/CommandPolicy.swift:67: function too complex, complexity 26, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/CommandPolicy.swift:282: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/CommandPolicy.swift:306: function too complex, complexity 12, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
