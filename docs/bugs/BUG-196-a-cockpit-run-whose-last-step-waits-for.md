---
type: bug
id: BUG-196
title: A Cockpit run whose last step waits for the owner cannot end
status: ready
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# A Cockpit run whose last step waits for the owner cannot end

## Summary

A run that did everything it could and needs the owner for the rest (a confirmation only a person gives, a process only they start) cannot finish. The supervisor parks a step by taking it out of the remaining plan, and for the last step MarkView refuses that. The run stays paused on a failed step, and the owner reads "failed" for work that is done.

## Steps to reproduce

1. Run a plan with a supervisor whose final verification finds one item that only the owner can do.
2. Wait for the supervisor's decisions.

## Expected

The run finishes. What remains is listed as waiting for the owner, and can be verified later.

## Actual

The supervisor's change is refused ("It leaves no step to run"), or it keeps a last step that fails again. The run waits for the owner on a failed step.

Related, in the same place: the last step is the read-only final verification by its position, and the supervisor is not told so. It put steps that write there, and MarkView refused their writes.

## Environment

MarkView 8.17.1, macOS 27.3

## Cause

`CockpitConversation.proposal` refuses a change that leaves no step from the stopped one. The workflow has commands to retry, to stop and to take a revision with at least one step; none finishes a run that waits on a failed step.
