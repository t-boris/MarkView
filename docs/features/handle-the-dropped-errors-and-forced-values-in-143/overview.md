---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-143
title: Handle the dropped errors and forced values in markview-ui-studio-api.js (4 places)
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

# Handle the dropped errors and forced values in markview-ui-studio-api.js (4 places)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-ui-studio-api.js:22: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-api.js:25: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-api.js:34: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-api.js:48: error swallowed, the catch block is empty

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
