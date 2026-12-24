---
type: feature
id: simplify-bookpdfrenderer-swift-6-problems
title: Simplify BookPDFRenderer.swift (6 problems)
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

# Simplify BookPDFRenderer.swift (6 problems)

## Idea

From the Project Audit.

- MarkView/Bridge/BookPDFRenderer.swift:100: function too long, lines 56, limit 50
- MarkView/Bridge/BookPDFRenderer.swift:100: function too complex, complexity 17, limit 10
- MarkView/Bridge/BookPDFRenderer.swift:225: function too complex, complexity 13, limit 10
- MarkView/Bridge/BookPDFRenderer.swift:167: nesting too deep, levels 5, limit 4
- MarkView/Bridge/BookPDFRenderer.swift:189: nesting too deep, levels 5, limit 4
- MarkView/Bridge/BookPDFRenderer.swift:203: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
