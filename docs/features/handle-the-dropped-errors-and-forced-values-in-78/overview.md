---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-78
title: Handle the dropped errors and forced values in CockpitSession+Recovery.swift (5 places)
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

# Handle the dropped errors and forced values in CockpitSession+Recovery.swift (5 places)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:470: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:486: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:506: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:556: error swallowed, try? drops the error and the result
- MarkView/Models/Cockpit/CockpitSession+Recovery.swift:683: error swallowed, try? drops the error and the result

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
