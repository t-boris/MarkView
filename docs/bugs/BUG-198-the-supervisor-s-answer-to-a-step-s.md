---
type: bug
id: BUG-198
title: The supervisor's answer to a step's agent is cut at 2,000 characters
status: done
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# The supervisor's answer to a step's agent is cut at 2,000 characters

## Summary

In a Cockpit run a step's agent asks the supervisor through markview_cockpit_ask. MarkView cuts the supervisor's answer at 2,000 characters before the agent receives it: CockpitSupervisor.parse applies textLimit, which is documented as what the run's log keeps of a question or an answer. The agent gets the first 2,000 characters and an ellipsis, and nothing says how much is missing. The question is cut the same way on its way to the supervisor: at 3,000 characters, its proposed answer at 1,000, each option at 300, and options after the tenth are dropped. Asking the same question again returns the remembered, cut reply. Of 421 exchanges in the saved runs, 36 answers end at the limit; in the run Boris reported, 3 of 10.

## Steps to reproduce

1. Run a Cockpit plan with a supervisor.
2. Let a step's agent ask a question whose answer needs more than 2,000 characters (several points to decide at once).

## Expected

The agent receives the supervisor's whole answer, and the supervisor reads the agent's whole question. A text MarkView cannot pass on is refused or marked with how much is missing, never shortened silently. The run's log shows what was exchanged.

## Actual

The answer ends after 2,000 characters with an ellipsis. The agent acts on half an answer or spends more of its 25 questions asking again.

## Environment

MarkView 9.2.0
