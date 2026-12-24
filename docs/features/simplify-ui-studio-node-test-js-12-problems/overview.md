---
type: feature
id: simplify-ui-studio-node-test-js-12-problems
title: Simplify ui-studio-node.test.js (12 problems)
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

# Simplify ui-studio-node.test.js (12 problems)

## Idea

From the Project Audit.

- tools/tests/ui-studio-node.test.js:434: function too complex, complexity 35, limit 10
- tools/tests/ui-studio-node.test.js:513: function too complex, complexity 26, limit 10
- tools/tests/ui-studio-node.test.js: file too large, lines 748, limit 500
- tools/tests/ui-studio-node.test.js:157: function too long, lines 86, limit 50
- tools/tests/ui-studio-node.test.js:434: function too long, lines 57, limit 50
- tools/tests/ui-studio-node.test.js:683: function too complex, complexity 18, limit 10
- tools/tests/ui-studio-node.test.js:329: function too complex, complexity 11, limit 10
- tools/tests/ui-studio-node.test.js:593: function too complex, complexity 11, limit 10
- tools/tests/ui-studio-node.test.js:261: nesting too deep, levels 6, limit 4
- tools/tests/ui-studio-node.test.js:91: nesting too deep, levels 5, limit 4
- tools/tests/ui-studio-node.test.js:157: nesting too deep, levels 5, limit 4
- tools/tests/ui-studio-node.test.js:287: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
