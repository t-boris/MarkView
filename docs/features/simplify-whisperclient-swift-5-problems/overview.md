---
type: feature
id: simplify-whisperclient-swift-5-problems
title: Simplify WhisperClient.swift (5 problems)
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

# Simplify WhisperClient.swift (5 problems)

## Idea

From the Project Audit.

- MarkView/Models/Dictation/WhisperClient.swift: file too large, lines 618, limit 500
- MarkView/Models/Dictation/WhisperClient.swift:13: type too large, lines 359, limit 300
- MarkView/Models/Dictation/WhisperClient.swift:342: function too long, lines 53, limit 50
- MarkView/Models/Dictation/WhisperClient.swift:546: function too complex, complexity 11, limit 10
- MarkView/Models/Dictation/WhisperClient.swift:141: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
