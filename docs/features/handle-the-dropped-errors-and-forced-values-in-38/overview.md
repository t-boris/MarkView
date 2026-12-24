---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-38
title: Handle the dropped errors and forced values in ArchitectureScanner.swift (22 places)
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

# Handle the dropped errors and forced values in ArchitectureScanner.swift (22 places)

## Idea

From the Project Audit.

- MarkView/Models/Architecture/ArchitectureScanner.swift:88: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/ArchitectureScanner.swift:194: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:377: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/ArchitectureScanner.swift:402: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:408: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:475: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:476: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:480: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:521: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:615: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:620: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:686: forced unwrap, cast or try, the value is used as if it could not be missing
- MarkView/Models/Architecture/ArchitectureScanner.swift:845: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:911: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:913: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:914: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:915: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:916: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:917: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:918: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:919: forced unwrap, cast or try, try! stops the program on an error
- MarkView/Models/Architecture/ArchitectureScanner.swift:920: forced unwrap, cast or try, try! stops the program on an error

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
