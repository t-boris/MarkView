---
type: feature
id: simplify-pdfcitation-swift-5-problems
title: Simplify PDFCitation.swift (5 problems)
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

# Simplify PDFCitation.swift (5 problems)

## Idea

From the Project Audit.

- MarkView/Models/Book/PDFCitation.swift:94: too many parameters, parameters 10, limit 5
- MarkView/Models/Book/PDFCitation.swift: file too large, lines 820, limit 500
- MarkView/Models/Book/PDFCitation.swift:600: function too complex, complexity 11, limit 10
- MarkView/Models/Book/PDFCitation.swift:600: nesting too deep, levels 5, limit 4
- MarkView/Models/Book/PDFCitation.swift:675: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
