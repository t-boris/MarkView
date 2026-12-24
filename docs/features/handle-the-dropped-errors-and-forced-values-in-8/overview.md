---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-8
title: Handle the dropped errors and forced values in CockpitExecution.swift (7 places)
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

# Handle the dropped errors and forced values in CockpitExecution.swift (7 places)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitExecution.swift:230: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitExecution.swift:257: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitExecution.swift:395: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitExecution.swift:422: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitExecution.swift:700: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitExecution.swift:714: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitExecution.swift:804: error swallowed, try? drops the error and the result

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
