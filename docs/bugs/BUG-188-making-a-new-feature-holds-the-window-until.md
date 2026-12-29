---
type: bug
id: BUG-188
title: Making a new feature holds the window until it is made
status: in-progress
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-29
provenance: Created by an AI agent through MarkView
schema: 1
---

# Making a new feature holds the window until it is made

## Summary

After Create in New Feature (and New Bug, and the first call of Quick Feature) the sheet stays over the window with "Analyzing…" for minutes; nothing else in the window can be used. Boris, 2026-12-29: move it to the background, open the feature right panel when it is ready.

## Steps to reproduce

1. Open a folder.
2. + > New Feature…, write a request, Create.
3. Try to open another document or tab.

## Expected

The sheet closes at once, the feature is made behind the window, and the right panel opens on it when it is made.

## Actual

The sheet stays with Analyzing… and a disabled Cancel until the assistant has answered and the sources and the issue are written.

## Environment

Unknown
