---
type: feature
id: simplify-markview-organism-view-js-164-problems
title: Simplify markview-organism-view.js (164 problems)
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

# Simplify markview-organism-view.js (164 problems)

## Idea

From the Project Audit.

- MarkView/Resources/Editor/js/markview-organism-view.js: file too large, lines 9391, limit 500
- MarkView/Resources/Editor/js/markview-organism-view.js:6596: function too long, lines 467, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:1995: function too long, lines 309, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:6139: function too long, lines 272, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:5424: function too long, lines 205, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:3071: function too long, lines 182, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:6596: function too complex, complexity 174, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7123: function too long, lines 173, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:8235: function too long, lines 165, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:1680: function too long, lines 147, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:5991: function too long, lines 145, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:1837: function too long, lines 144, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:7831: function too long, lines 144, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:1995: function too complex, complexity 141, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4943: function too long, lines 134, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:6440: function too long, lines 134, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:7425: function too long, lines 113, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:4738: function too long, lines 110, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:6139: function too complex, complexity 110, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8559: function too long, lines 108, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:2573: function too long, lines 107, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:5630: function too long, lines 103, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:7713: function too long, lines 101, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:5991: function too complex, complexity 95, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3071: function too complex, complexity 90, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4738: function too complex, complexity 83, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7831: function too complex, complexity 82, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1680: function too complex, complexity 81, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2475: function too complex, complexity 75, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8235: function too complex, complexity 75, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1419: function too complex, complexity 70, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7123: function too complex, complexity 67, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4943: function too complex, complexity 60, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7995: function too complex, complexity 58, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5424: function too complex, complexity 55, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:6440: function too complex, complexity 55, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1837: function too complex, complexity 51, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2954: function too complex, complexity 47, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4443: function too complex, complexity 47, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8953: function too complex, complexity 44, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7425: function too complex, complexity 42, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8559: function too complex, complexity 42, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7713: function too complex, complexity 39, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7313: function too complex, complexity 37, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1171: function too complex, complexity 36, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1582: function too complex, complexity 36, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5630: function too complex, complexity 36, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5869: function too complex, complexity 36, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4684: function too complex, complexity 33, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1232: function too complex, complexity 30, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4093: function too complex, complexity 29, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1353: function too complex, complexity 28, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3802: function too complex, complexity 28, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5124: function too complex, complexity 27, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7551: function too complex, complexity 27, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8137: function too complex, complexity 27, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1317: function too complex, complexity 26, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8787: function too complex, complexity 26, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js: complex file that changes often, 25 changes in 12 months, complexity 3524
- MarkView/Resources/Editor/js/markview-organism-view.js:7123: nesting too deep, levels 7, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:1582: function too long, lines 96, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:5869: function too long, lines 88, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:8137: function too long, lines 85, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:7995: function too long, lines 82, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:4006: function too long, lines 81, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:7551: function too long, lines 81, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:1419: function too long, lines 80, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:2475: function too long, lines 80, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:4443: function too long, lines 79, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:8469: function too long, lines 79, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:4093: function too long, lines 75, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:2341: function too long, lines 74, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:7313: function too long, lines 73, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:2954: function too long, lines 71, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:9226: function too long, lines 71, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:5124: function too long, lines 70, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:4558: function too long, lines 67, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:8953: function too long, lines 63, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:1232: function too long, lines 62, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:2682: function too long, lines 62, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:5334: function too long, lines 62, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:1353: function too long, lines 60, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:7644: function too long, lines 59, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:4684: function too long, lines 53, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:1171: function too long, lines 51, limit 50
- MarkView/Resources/Editor/js/markview-organism-view.js:4894: function too complex, complexity 25, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2788: function too complex, complexity 24, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3845: function too complex, complexity 22, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4006: function too complex, complexity 22, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3411: function too complex, complexity 20, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3975: function too complex, complexity 20, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8469: function too complex, complexity 20, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8679: function too complex, complexity 20, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2341: function too complex, complexity 19, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2573: function too complex, complexity 19, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2908: function too complex, complexity 19, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3287: function too complex, complexity 19, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5737: function too complex, complexity 19, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8085: function too complex, complexity 19, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4558: function too complex, complexity 18, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5963: function too complex, complexity 18, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:7644: function too complex, complexity 18, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8423: function too complex, complexity 18, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1115: function too complex, complexity 17, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3028: function too complex, complexity 17, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2682: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2769: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2817: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3604: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3721: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4523: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8835: function too complex, complexity 16, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1147: function too complex, complexity 15, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1542: function too complex, complexity 15, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2880: function too complex, complexity 15, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3438: function too complex, complexity 15, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4184: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4328: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4366: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5249: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:8724: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:9303: function too complex, complexity 14, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:70: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3767: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4858: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5212: function too complex, complexity 13, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2745: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3350: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:3939: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:5081: function too complex, complexity 12, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:544: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1043: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1526: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:2433: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:4412: function too complex, complexity 11, limit 10
- MarkView/Resources/Editor/js/markview-organism-view.js:1582: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:1837: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:3454: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:4006: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:4093: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:5869: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:6596: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:8235: nesting too deep, levels 6, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:1147: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:1353: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:1680: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:2475: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:2573: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:3071: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:4412: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:4443: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:4894: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:4943: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:5737: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:6139: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:6440: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:7313: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:7425: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:7551: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:7644: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:7713: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:7831: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:8469: nesting too deep, levels 5, limit 4
- MarkView/Resources/Editor/js/markview-organism-view.js:8559: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
