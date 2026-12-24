---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-47
title: Handle the dropped errors and forced values in XRayContent.swift (8 places)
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

# Handle the dropped errors and forced values in XRayContent.swift (8 places)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/XRayContent.swift:88: error swallowed, try? drops the error and the result
- MarkView/Models/Architecture/XRayContent.swift:89: error swallowed, try? drops the error and the result
- MarkView/Models/Architecture/XRayContent.swift:97: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/XRayContent.swift:184: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/XRayContent.swift:187: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/XRayContent.swift:417: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/XRayContent.swift:418: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/XRayContent.swift:421: forced unwrap, cast or try, the value is used as if it could not be missing

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
