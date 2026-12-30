---
type: bug
id: BUG-199
title: Cockpit waits on an agent whose program refuses to answer
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# Cockpit waits on an agent whose program refuses to answer

## Summary

The program of a step's agent can end a turn with an error in place of an answer: its provider refuses the conversation, a limit is spent, the connection is lost. The agent then waits for the next message and answers every one of them with the same error. Cockpit does not see this. It waits 20 minutes, types its reminder into the same conversation, waits 20 more, interrupts the step and starts it again with the same agent. In the run Boris reported, Codex recorded the error in its own session log (a turn that ended with an error object, code cyber_policy) five minutes into the step; Cockpit asked for a report twenty minutes later and got the same error back. The tab and the list of agents showed the terminal as idle, 'Waiting for you'. Cockpit already hands a step to another agent when the agent itself reports that it cannot work (agent_unavailable), but only for prerequisite steps, and an agent whose program refuses cannot report anything.

## Steps to reproduce

1. Run a Cockpit plan with a step given to an agent whose provider refuses the step's conversation (Codex, a review of access rights).
2. Watch the step after the refusal.

## Expected

Cockpit reads the error from the agent's own session log, ends the attempt at once with the program's message as the reason, and gives the step to another agent when the plan's approval delegated substitutions. The terminal is shown as stopped by an error, not as idle.

## Actual

The step sits for 40 minutes, a reminder is typed into a conversation that cannot answer, and the step is started again with the same agent.

## Environment

MarkView 9.2.0, Codex CLI 0.180.0
