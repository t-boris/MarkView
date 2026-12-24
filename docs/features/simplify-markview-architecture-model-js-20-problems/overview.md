---
type: feature
id: simplify-markview-architecture-model-js-20-problems
title: Simplify markview-architecture-model.js (20 problems)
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

# Simplify markview-architecture-model.js (20 problems)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-architecture-model.js:760: function too complex, complexity 78, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:857: function too complex, complexity 77, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:577: function too complex, complexity 47, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js: file too large, lines 947, limit 500
- MarkView/Resources/Editor/js/markview-architecture-model.js:577: function too long, lines 92, limit 50
- MarkView/Resources/Editor/js/markview-architecture-model.js:857: function too long, lines 63, limit 50
- MarkView/Resources/Editor/js/markview-architecture-model.js:760: function too long, lines 54, limit 50
- MarkView/Resources/Editor/js/markview-architecture-model.js:184: function too complex, complexity 18, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:218: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:517: function too complex, complexity 15, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:722: function too complex, complexity 15, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:255: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:500: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:534: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:698: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:374: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:385: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:678: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-architecture-model.js:577: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-architecture-model.js:857: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
