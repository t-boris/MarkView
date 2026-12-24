---
type: feature
id: simplify-markview-organism-model-js-55-problems
title: Simplify markview-organism-model.js (55 problems)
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

# Simplify markview-organism-model.js (55 problems)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-organism-model.js: file too large, lines 4411, limit 500
- MarkView/Resources/Editor/js/markview-organism-model.js:3092: function too long, lines 651, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:1699: function too long, lines 243, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:3092: function too complex, complexity 228, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:3973: function too long, lines 187, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:2139: function too long, lines 160, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:1137: function too long, lines 144, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:2852: function too long, lines 132, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:4197: function too long, lines 122, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:3973: function too complex, complexity 120, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2536: function too long, lines 117, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:2674: function too long, lines 116, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:1699: function too complex, complexity 75, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:4197: function too complex, complexity 65, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:1030: function too complex, complexity 64, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:1137: function too complex, complexity 53, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2383: function too complex, complexity 44, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2674: function too complex, complexity 44, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:1463: function too complex, complexity 43, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2852: function too complex, complexity 42, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:1308: function too complex, complexity 40, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2536: function too complex, complexity 35, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:3005: function too complex, complexity 30, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:1577: function too complex, complexity 29, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:3860: function too complex, complexity 27, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:949: nesting too deep, levels 7, limit 4
- MarkView/Resources/Editor/js/markview-organism-model.js:3092: nesting too deep, levels 7, limit 4
- MarkView/Resources/Editor/js/markview-organism-model.js:1030: function too long, lines 96, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:1463: function too long, lines 95, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:854: function too long, lines 85, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:1308: function too long, lines 79, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:3860: function too long, lines 74, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:3005: function too long, lines 72, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:2053: function too long, lines 70, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:2383: function too long, lines 62, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:2460: function too long, lines 59, limit 50
- MarkView/Resources/Editor/js/markview-organism-model.js:2460: function too complex, complexity 25, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:480: function too complex, complexity 24, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2053: function too complex, complexity 24, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:3941: function too complex, complexity 21, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:949: function too complex, complexity 19, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:854: function too complex, complexity 17, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js: complex file that changes often, 16 changes in 12 months, complexity 1337
- MarkView/Resources/Editor/js/markview-organism-model.js:2801: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:801: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:1009: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2139: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:513: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2362: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-organism-model.js:2139: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-model.js:1137: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-model.js:1308: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-model.js:1463: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-model.js:1699: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-model.js:4197: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
