---
type: feature
id: simplify-pdfreader-swift-5-problems
title: Simplify PDFReader.swift (5 problems)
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

# Simplify PDFReader.swift (5 problems)

## Idea

From the Project Audit.

- MarkView/Models/Book/PDFReader.swift: file too large, lines 609, limit 500
- MarkView/Models/Book/PDFReader.swift:98: type too large, lines 343, limit 300
- MarkView/Models/Book/PDFReader.swift:152: function too long, lines 77, limit 50
- MarkView/Models/Book/PDFReader.swift:152: function too complex, complexity 16, limit 10
- MarkView/Models/Book/PDFReader.swift:317: function too complex, complexity 11, limit 10

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
