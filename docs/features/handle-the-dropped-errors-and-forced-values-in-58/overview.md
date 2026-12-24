---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-58
title: Handle the dropped errors and forced values in PrototypeSession.swift (5 places)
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

# Handle the dropped errors and forced values in PrototypeSession.swift (5 places)

## Idea

From the Project Audit.

- MarkView/Models/Prototype/PrototypeSession.swift:503: error swallowed, try? drops the error and the result
- MarkView/Models/Prototype/PrototypeSession.swift:544: error swallowed, try? drops the error and the result
- MarkView/Models/Prototype/PrototypeSession.swift:587: error swallowed, try? drops the error and the result
- MarkView/Models/Prototype/PrototypeSession.swift:974: error swallowed, try? drops the error and the result
- MarkView/Models/Prototype/PrototypeSession.swift:1028: error swallowed, try? drops the error and the result

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
