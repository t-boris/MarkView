---
type: feature
id: simplify-pdfreaderview-swift-10-problems
title: Simplify PDFReaderView.swift (10 problems)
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

# Simplify PDFReaderView.swift (10 problems)

## Idea

From the Project Audit.

- MarkView/Views/Book/PDFReaderView.swift: file too large, lines 613, limit 500
- MarkView/Views/Book/PDFReaderView.swift:4: type too large, lines 320, limit 300
- MarkView/Views/Book/PDFReaderView.swift:168: function too long, lines 76, limit 50
- MarkView/Views/Book/PDFReaderView.swift:38: function too long, lines 61, limit 50
- MarkView/Views/Book/PDFReaderView.swift:395: function too long, lines 51, limit 50
- MarkView/Views/Book/PDFReaderView.swift:168: nesting too deep, levels 6, limit 4
- MarkView/Views/Book/PDFReaderView.swift:245: nesting too deep, levels 6, limit 4
- MarkView/Views/Book/PDFReaderView.swift:486: nesting too deep, levels 6, limit 4
- MarkView/Views/Book/PDFReaderView.swift:38: nesting too deep, levels 5, limit 4
- MarkView/Views/Book/PDFReaderView.swift:395: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
