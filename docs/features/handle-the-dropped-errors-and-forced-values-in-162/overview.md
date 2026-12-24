---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-162
title: Handle the dropped errors and forced values in QARegressionExportModel.swift (2 places)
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

# Handle the dropped errors and forced values in QARegressionExportModel.swift (2 places)

## Idea

From the Project Audit.

- MarkView/Models/QA/QARegressionExportModel.swift:427: error swallowed, the catch block is empty
- MarkView/Models/QA/QARegressionExportModel.swift:108: error swallowed, try? drops the error and the result

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
