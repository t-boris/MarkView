---
type: feature
id: simplify-markview-research-map-panel-js-10-problems
title: Simplify markview-research-map-panel.js (10 problems)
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

# Simplify markview-research-map-panel.js (10 problems)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-research-map-panel.js:68: function too complex, complexity 31, limit 10
- MarkView/Resources/Editor/js/markview-research-map-panel.js:354: too many parameters, parameters 9, limit 5
- MarkView/Resources/Editor/js/markview-research-map-panel.js: file too large, lines 586, limit 500
- MarkView/Resources/Editor/js/markview-research-map-panel.js:68: function too long, lines 83, limit 50
- MarkView/Resources/Editor/js/markview-research-map-panel.js:333: function too complex, complexity 17, limit 10
- MarkView/Resources/Editor/js/markview-research-map-panel.js:186: function too complex, complexity 15, limit 10
- MarkView/Resources/Editor/js/markview-research-map-panel.js:505: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-research-map-panel.js:354: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-research-map-panel.js:68: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-research-map-panel.js:377: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
