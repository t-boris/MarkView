---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-48
title: Handle the dropped errors and forced values in CockpitRecoveryAndSubstitution.swift (6 places)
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

# Handle the dropped errors and forced values in CockpitRecoveryAndSubstitution.swift (6 places)

## Idea

From the Project Audit.

- MarkView/Models/Cockpit/CockpitRecoveryAndSubstitution.swift:287: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Cockpit/CockpitRecoveryAndSubstitution.swift:292: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Cockpit/CockpitRecoveryAndSubstitution.swift:297: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Cockpit/CockpitRecoveryAndSubstitution.swift:381: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Cockpit/CockpitRecoveryAndSubstitution.swift:519: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Cockpit/CockpitRecoveryAndSubstitution.swift:649: error swallowed, try? drops the error and the result

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
