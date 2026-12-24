---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-144
title: Handle the dropped errors and forced values in markview-ui-studio-core.js (4 places)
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

# Handle the dropped errors and forced values in markview-ui-studio-core.js (4 places)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-ui-studio-core.js:63: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-core.js:184: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-core.js:199: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-core.js:327: error swallowed, the catch block is empty

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
