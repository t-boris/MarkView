---
type: feature
id: simplify-markview-architecture-panels-js-11-problems
title: Simplify markview-architecture-panels.js (11 problems)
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

# Simplify markview-architecture-panels.js (11 problems)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-architecture-panels.js:234: function too long, lines 158, limit 50
- MarkView/Resources/Editor/js/markview-architecture-panels.js:64: function too complex, complexity 60, limit 10
- MarkView/Resources/Editor/js/markview-architecture-panels.js:234: function too complex, complexity 59, limit 10
- MarkView/Resources/Editor/js/markview-architecture-panels.js:512: function too complex, complexity 28, limit 10
- MarkView/Resources/Editor/js/markview-architecture-panels.js: file too large, lines 591, limit 500
- MarkView/Resources/Editor/js/markview-architecture-panels.js:64: function too long, lines 95, limit 50
- MarkView/Resources/Editor/js/markview-architecture-panels.js:193: function too complex, complexity 20, limit 10
- MarkView/Resources/Editor/js/markview-architecture-panels.js:417: function too complex, complexity 15, limit 10
- MarkView/Resources/Editor/js/markview-architecture-panels.js:566: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-architecture-panels.js:461: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-architecture-panels.js:234: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
