---
type: bug
id: BUG-200
title: Cockpit statistics lose what earlier attempts spent and count other sessions
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# Cockpit statistics lose what earlier attempts spent and count other sessions

## Summary

The figures of a Cockpit run (time, requests, tokens, bugs) are not what the run spent. A step keeps one time window, and every new attempt of it (a retry, continuing after a stop, a changed plan, another agent) writes the window again, so the time and the tokens of the earlier attempts leave the totals and the agent that did them is forgotten. The tokens and requests of a step are every call of that assistant on this Mac inside the window, whatever project or terminal made them. Bugs are counted once in every step that names them.

## Steps to reproduce

1. Run a Cockpit plan and let a step work for a while.
2. Stop the run, give the step to another agent in Edit plan and continue.
3. Open the run's telemetry and compare it with what it showed before the stop.
4. Keep another session of the same assistant working in another project while a step runs, and compare the step's tokens with its own session log.

## Expected

A restart only adds. Every attempt of a step is kept with its own agent, model, time and usage, and the totals are their sum, also for a step the plan no longer has. A step's requests and tokens are those of its own agent's session and of that session's subagents, nothing else. A bug counts once in the run.

## Actual

On the run Boris reported, a step lost the 30 minutes and all the tokens of the attempt of its first agent after a stop and a restart with another agent, and another step shows 2.6 minutes of its 35. The sum of the steps' times is 97 minutes while the agents worked 158. A step shows 26.5M tokens and 127 requests of which 15.2M and 92 are its own; the rest belongs to sessions of the same assistant in other projects. The run shows 83 bugs filed where 58 different bugs exist.

## Environment

MarkView 9.2.0
