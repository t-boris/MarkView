---
type: feature
id: simplify-auditlayers-swift-9-problems
title: Simplify AuditLayers.swift (9 problems)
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

# Simplify AuditLayers.swift (9 problems)

## Idea

From the Project Audit.

- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift: file too large, lines 570, limit 500
- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift:489: function too long, lines 52, limit 50
- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift:489: function too complex, complexity 22, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift:237: function too complex, complexity 14, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift:373: function too complex, complexity 14, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift:100: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift:397: function too complex, complexity 12, limit 10
- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift:373: nesting too deep, levels 5, limit 4
- Packages/MarkViewCore/Sources/MarkViewCore/AuditLayers.swift:397: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
