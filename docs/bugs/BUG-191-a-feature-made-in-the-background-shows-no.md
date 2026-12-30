---
type: bug
id: BUG-191
title: A feature made in the background shows no progress
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
regression_of: BUG-188
schema: 1
---

# A feature made in the background shows no progress

## Summary

Since 8.15.0 (BUG-188) New Feature, Quick Feature and New Bug are made behind the window. The only sign of the work is a dot of 7 points on the toolbar "+", and a line in that menu whose time ("under a minute", "3 min") is taken when the menu opens. Nothing in the window says that the assistant is alive, what it is doing, how long it has worked or how long such work usually takes. Reported by Boris on 2026-12-30 (MarkView 8.17.1): "I do not see what is going on: whether the process advances, how long it takes. I need some progress shown."

## Steps to reproduce

1. Press + and choose New Feature.
2. Describe a feature and press Create.
3. Look at the window while the assistant works.

## Expected

The window shows each feature or bug that is being made: what the assistant is doing now, which step of the making it is at, how long it has worked and how long this usually takes; it can be stopped from there.

## Actual

The sheet closes and the window looks as if nothing were happening. A small dot sits on the + button; the menu under it names the item and a time that does not move.

## Environment

MarkView 8.17.1, macOS 27.3
