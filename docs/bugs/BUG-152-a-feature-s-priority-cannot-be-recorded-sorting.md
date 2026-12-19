---
type: bug
id: BUG-152
title: "A feature's priority cannot be recorded: sorting reads a field nothing writes"
status: in-review
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-19
provenance: Created by an AI agent through MarkView
schema: 1
---

# A feature's priority cannot be recorded: sorting reads a field nothing writes

## Summary

The feature list sorts by priority (IssueListing.priorityRank reads `priority` from the overview front matter: critical/p0, high/p1, medium/p2, low/p3), but nothing in MarkView writes that field: markview_update_feature and markview_create_feature have no priority parameter, and the feature panel has no control for it. Sorting by priority therefore puts every feature in the 'no priority' group.

## Steps to reproduce

1. Ask an agent to set a feature's priority through the MarkView tools: markview_update_feature has no such parameter
2. Look for a priority control in the feature panel: there is none
3. Sort the feature list by priority: no feature has one

## Expected

A feature's priority (critical, high, medium, low, or none) can be set in the feature panel header, with markview_update_feature (empty string clears it) and with markview_create_feature; sorting by priority uses it.

## Actual

No way to record it except editing the overview front matter by hand.

## Environment

MarkView 7.60.0
