---
type: feature
id: handle-the-dropped-errors-and-forced-values-in-110
title: Handle the dropped errors and forced values in markview-ui-studio-node.cjs (13 places)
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

# Handle the dropped errors and forced values in markview-ui-studio-node.cjs (13 places)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:84: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:105: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:201: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:210: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:240: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:295: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:297: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:332: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:363: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:378: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:442: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:463: error swallowed, the catch block is empty
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:477: error swallowed, the catch block is empty

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
