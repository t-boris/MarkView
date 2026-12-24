---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-96
title: Handle the dropped errors and forced values in markview-render.js (4 places)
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

# Handle the dropped errors and forced values in markview-render.js (4 places)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-render.js:18: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-render.js:67: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-render.js:72: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-render.js:73: error swallowed, the catch block is empty

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
