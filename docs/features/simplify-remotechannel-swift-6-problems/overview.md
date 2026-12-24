---
type: feature
id: simplify-remotechannel-swift-6-problems
title: Simplify RemoteChannel.swift (6 problems)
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

# Simplify RemoteChannel.swift (6 problems)

## Idea

From the Project Audit.

- MarkView/Models/Remote/RemoteChannel.swift:82: nesting too deep, levels 7, limit 4
- MarkView/Models/Remote/RemoteChannel.swift:164: function too complex, complexity 17, limit 10
- MarkView/Models/Remote/RemoteChannel.swift:30: function too complex, complexity 12, limit 10
- MarkView/Models/Remote/RemoteChannel.swift:110: function too complex, complexity 12, limit 10
- MarkView/Models/Remote/RemoteChannel.swift:82: function too complex, complexity 11, limit 10
- MarkView/Models/Remote/RemoteChannel.swift:110: nesting too deep, levels 5, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
