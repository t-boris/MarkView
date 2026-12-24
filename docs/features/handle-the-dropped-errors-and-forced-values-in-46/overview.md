---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-46
title: Handle the dropped errors and forced values in CodeArchitecture.swift (14 places)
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

# Handle the dropped errors and forced values in CodeArchitecture.swift (14 places)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/CodeArchitecture.swift:146: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:249: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:254: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:256: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:267: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:280: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:290: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:381: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:386: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:397: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:398: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:707: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:716: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/CodeArchitecture.swift:726: forced unwrap, cast or try, try! stops the program on an error

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
