---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-56
title: Handle the dropped errors and forced values in UIStudioChanges.swift (6 places)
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

# Handle the dropped errors and forced values in UIStudioChanges.swift (6 places)

## Idea

From the Project Audit.

- MarkView/Models/UIStudio/UIStudioChanges.swift:80: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/UIStudio/UIStudioChanges.swift:224: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/UIStudio/UIStudioChanges.swift:239: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/UIStudio/UIStudioChanges.swift:319: error swallowed, try? drops the error and the result
- MarkView/Models/UIStudio/UIStudioChanges.swift:324: error swallowed, try? drops the error and the result
- MarkView/Models/UIStudio/UIStudioChanges.swift:325: error swallowed, try? drops the error and the result

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
