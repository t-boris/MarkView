---
type: bug
id: BUG-153
title: "The feature discussion only talks: a change the person asks for reaches neither the specification nor the preview"
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-19
provenance: Created by an AI agent through MarkView
related: BUG-151
schema: 1
---

# The feature discussion only talks: a change the person asks for reaches neither the specification nor the preview

## Summary

Boris reviews a feature's HTML preview and says in the feature discussion what to change. The discussion turn is a read-only reply: at most it proposes a decision card ("Create Decision"), and even a created decision is not written into the requirements until some later review or resolution applies it. The HTML preview is generated without the discussion, so it does not reflect what was said there, and a request to fix the preview (BUG-151) only gets a text answer that claims a permission or write the discussion cannot make.

## Steps to reproduce

1. Open a feature with an HTML preview in the feature panel
2. Write in the discussion: 'Move the filter above the list and add an empty state'
3. Look at the requirements, the decisions and the preview

## Expected

What the person asks to change in the discussion is carried out by MarkView: a change of the specification is recorded as the person's decision, written into the affected requirements and overview, and drawn into the preview; a change of the preview alone (fix, missing state) redraws the preview. The preview is always generated with the discussion, so it reflects everything said there. The discussion reports what MarkView did (ids changed, preview updated or why not), never a write it did not make.

## Actual

Only a text reply and an optional decision card; requirements and preview stay as they were; the reply may claim the change is blocked by read-only mode or was permitted.

## Environment

MarkView 7.60.0
