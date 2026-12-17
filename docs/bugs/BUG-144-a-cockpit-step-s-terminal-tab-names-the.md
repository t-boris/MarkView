---
type: bug
id: BUG-144
title: A Cockpit step's terminal tab names the project's model, not the model the step runs
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-17
provenance: Created by an AI agent through MarkView
schema: 1
---

# A Cockpit step's terminal tab names the project's model, not the model the step runs

## Summary

When Copilot Cockpit opens an agent terminal for a step, the agent is started with the step's own model from the approved plan, but the tab is titled with the model chosen for that assistant in the project. In pickup-sim (2026-12-17 14:51) step 2 "Check implementation and delivery access" (Claude Code, opus) ran with Opus, yet its tab read "Claude Code · sonnet", next to step 1's Codex tab. It looked as if Claude Code Sonnet had taken step 1 "Map the complete feature backlog", which in fact ran on Codex gpt-6.3-astra.

## Steps to reproduce

1. Choose sonnet as Claude Code's model for the project
2. Approve a Cockpit plan whose Claude Code step names model opus, and start it
3. Look at the AI panel while the step runs

## Expected

The tab reads "Claude Code · opus": the model the agent was started with.

## Actual

The tab reads "Claude Code · sonnet" (the project's choice), while the agent runs opus. AITerminalsController.openAITerminal passes the step's model to the command and to TerminalSession.model, but terminalTitle uses chosenModel(for:).

## Environment

MarkView 7.55.0, pickup-sim, run "Deliver All Fifty Pickup Sim Features"
