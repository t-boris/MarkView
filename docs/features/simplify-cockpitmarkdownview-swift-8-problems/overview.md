---
type: feature
id: simplify-cockpitmarkdownview-swift-8-problems
title: Simplify CockpitMarkdownView.swift (8 problems)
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

# Simplify CockpitMarkdownView.swift (8 problems)

## Idea

From the Project Audit.

- MarkView/Views/Cockpit/CockpitMarkdownView.swift:21: function too long, lines 121, limit 50
- MarkView/Views/Cockpit/CockpitMarkdownView.swift:21: function too complex, complexity 34, limit 10
- MarkView/Views/Cockpit/CockpitMarkdownView.swift:304: function too long, lines 64, limit 50
- MarkView/Views/Cockpit/CockpitMarkdownView.swift:227: function too complex, complexity 13, limit 10
- MarkView/Views/Cockpit/CockpitMarkdownView.swift:304: function too complex, complexity 13, limit 10
- MarkView/Views/Cockpit/CockpitMarkdownView.swift:21: nesting too deep, levels 5, limit 4
- MarkView/Views/Cockpit/CockpitMarkdownView.swift:304: nesting too deep, levels 5, limit 4
- MarkView/Views/Cockpit/CockpitMarkdownView.swift:376: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
