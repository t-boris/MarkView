---
type: feature
id: simplify-markview-ui-studio-node-cjs-8-problems
title: Simplify markview-ui-studio-node.cjs (8 problems)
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

# Simplify markview-ui-studio-node.cjs (8 problems)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:310: function too long, lines 52, limit 50
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:155: function too complex, complexity 21, limit 10
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:310: function too complex, complexity 20, limit 10
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:89: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:155: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:219: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:261: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-ui-studio-node.cjs:310: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
