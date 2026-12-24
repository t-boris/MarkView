---
type: feature
id: simplify-markview-code-js-18-problems
title: Simplify markview-code.js (18 problems)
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

# Simplify markview-code.js (18 problems)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-code.js: file too large, lines 1396, limit 500
- MarkView/Resources/Editor/js/markview-code.js:596: function too complex, complexity 65, limit 10
- MarkView/Resources/Editor/js/markview-code.js:596: function too long, lines 80, limit 50
- MarkView/Resources/Editor/js/markview-code.js:105: function too long, lines 74, limit 50
- MarkView/Resources/Editor/js/markview-code.js:1077: function too long, lines 71, limit 50
- MarkView/Resources/Editor/js/markview-code.js:684: function too long, lines 57, limit 50
- MarkView/Resources/Editor/js/markview-code.js:456: function too long, lines 52, limit 50
- MarkView/Resources/Editor/js/markview-code.js:1077: function too complex, complexity 23, limit 10
- MarkView/Resources/Editor/js/markview-code.js:684: function too complex, complexity 20, limit 10
- MarkView/Resources/Editor/js/markview-code.js:105: function too complex, complexity 17, limit 10
- MarkView/Resources/Editor/js/markview-code.js:456: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-code.js:422: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-code.js:332: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-code.js:1307: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-code.js:1345: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-code.js:105: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-code.js:456: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-code.js:1307: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
