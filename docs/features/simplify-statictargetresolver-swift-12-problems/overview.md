---
type: feature
id: simplify-statictargetresolver-swift-12-problems
title: Simplify StaticTargetResolver.swift (12 problems)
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

# Simplify StaticTargetResolver.swift (12 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:278: function too long, lines 165, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:278: function too complex, complexity 44, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:145: function too complex, complexity 36, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:278: too many parameters, parameters 9, limit 5
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift: file too large, lines 602, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:145: function too long, lines 82, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:107: function too complex, complexity 20, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:234: function too complex, complexity 18, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:145: nesting too deep, levels 6, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:107: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:278: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/StaticTargetResolver.swift:552: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
