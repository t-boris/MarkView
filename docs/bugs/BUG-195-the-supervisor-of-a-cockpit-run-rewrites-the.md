---
type: bug
id: BUG-195
title: The supervisor of a Cockpit run rewrites the last step until its run limit
status: ready
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# The supervisor of a Cockpit run rewrites the last step until its run limit

## Summary

The supervisor decides a stopped step in the owner's place at most twice; after that it must park the step. The count is kept by the step's id, and a change that replaces the step by a new one starts it again. A stop that cannot be passed is then rewritten until the limit of 20 decisions in a run.

## Steps to reproduce

1. Let the last step of a run with a supervisor fail for a reason the run cannot remove.
2. Watch the supervisor's decisions.

## Expected

After two decisions that did not get the run past the stop, the supervisor parks it for the owner.

## Actual

In the run Boris reported on 2026-12-30 the supervisor replaced the last step 18 times in 78 minutes, each time under a new title, and stopped only at the run limit.

## Environment

MarkView 8.17.1, macOS 27.3

## Cause

`CockpitAutopilot.decisions(on:in:)` counts the supervisor's messages by `stepID`; `decide` computes `mustPark` from it. A new step has no decisions.
