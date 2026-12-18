---
type: bug
id: BUG-148
title: A Cockpit step whose agent never starts working waits until a person closes its terminal
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-18
provenance: Created by an AI agent through MarkView
related: BUG-146
schema: 1
---

# A Cockpit step whose agent never starts working waits until a person closes its terminal

## Summary

In the managed run of 2026-12-18 (run B463CA87 of another project) step 11 "Fix the review findings" was given to Claude Code at 05:26:02. No Claude session of that project has a single entry between 05:26 and 07:50: the agent never took its assignment. Cockpit recorded nothing for 2 h 24 min. At 07:50:41 the person closed the agent terminal; the run recorded "The agent terminal was closed before reporting a result", verified that the interruption left no side effects and restarted the step two seconds later, and the step then worked.

Cause: a step with no sign of life only produces the notice "A Cockpit step has gone quiet" after 20 minutes (`CockpitSession.watchSilence`). Nothing interrupts it, so an unattended run stands still until a person acts, although the recovery for an interrupted step (reconciliation, clean retry, retry limit) already exists and is what ran after the terminal was closed by hand.

## Expected

A step attempt that shows no sign of life for the silence threshold (20 minutes: no call to MarkView with its ticket and nothing printed in its terminal) is interrupted by Cockpit itself with a reason that says so. The run then takes the existing path of an interrupted step: retried when the interruption left no side effects, paused for the person otherwise or when the retry limit is reached.

## Actual

The step stays "running" indefinitely; 2 h 24 min of a 9.5 h run were lost this way.

## Environment

MarkView 7.58.0, macOS 27.2, Claude Code as the step agent
