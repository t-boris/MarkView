---
type: feature
id: simplify-markview-ui-studio-sdk-js-10-problems
title: Simplify markview-ui-studio-sdk.js (10 problems)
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

# Simplify markview-ui-studio-sdk.js (10 problems)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:472: function too long, lines 256, limit 50
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:175: function too long, lines 214, limit 50
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:175: function too complex, complexity 89, limit 10
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:472: function too complex, complexity 68, limit 10
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:175: nesting too deep, levels 7, limit 4
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js: file too large, lines 832, limit 500
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:412: function too complex, complexity 21, limit 10
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:119: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:412: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-ui-studio-sdk.js:472: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
