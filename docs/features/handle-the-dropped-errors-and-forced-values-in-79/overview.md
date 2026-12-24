---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-79
title: Handle the dropped errors and forced values in InsightArchiveExporter.swift (5 places)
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

# Handle the dropped errors and forced values in InsightArchiveExporter.swift (5 places)

## Idea

From the Project Audit.

- MarkView/Models/Insight/InsightArchiveExporter.swift:73: error swallowed, try? drops the error and the result
- MarkView/Models/Insight/InsightArchiveExporter.swift:99: error swallowed, try? drops the error and the result
- MarkView/Models/Insight/InsightArchiveExporter.swift:104: error swallowed, try? drops the error and the result
- MarkView/Models/Insight/InsightArchiveExporter.swift:116: error swallowed, try? drops the error and the result
- MarkView/Models/Insight/InsightArchiveExporter.swift:131: error swallowed, try? drops the error and the result

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
