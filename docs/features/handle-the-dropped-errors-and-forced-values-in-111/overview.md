---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-111
title: Handle the dropped errors and forced values in BookBuilder.swift (11 places)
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

# Handle the dropped errors and forced values in BookBuilder.swift (11 places)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/BookBuilder.swift:153: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/BookBuilder.swift:404: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:405: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:406: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:407: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:408: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:409: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:410: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:411: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:417: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/BookBuilder.swift:680: forced unwrap, cast or try, the value is used as if it could not be missing

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
