---
type: bug
id: BUG-150
title: A Cockpit step whose agent never took the assignment waits 20 minutes, or forever when the agent's screen keeps repainting
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-19
provenance: Created by an AI agent through MarkView
related: BUG-148
schema: 1
---

# A Cockpit step whose agent never took the assignment waits 20 minutes, or forever when the agent's screen keeps repainting

## Summary

Found with the real Codex 0.179.0 in an invisible copy of the Debug app (main, 7.58.4). In a folder Codex has not seen it asks "Trust this folder?" with "Trust and continue" preselected. The pasted assignment and its Enter answer the question, Codex goes to its empty prompt and the assignment is lost: the step showed no report for 7 minutes. A second run in the same folder (trust saved) finished with both steps passed. Two defects follow. (1) An idle Codex keeps repainting its screen (545 chunks of output in 60 idle seconds, measured), so the silence rule of 7.58.3, which counts terminal output as a sign of life, never fires for it: the step waits until a person closes the terminal. (2) For an agent whose idle screen is silent (Claude Code at an empty prompt) the wait is the full 20 minutes although nothing at all happened after the assignment. In 247 steps of 22 recorded runs the agent's first call to MarkView came after 23 s (median), 96 s (95 %), 17 minutes at most.

## Steps to reproduce

1. Create a project folder Codex has never been started in
2. Approve a Cockpit plan whose step is given to Codex
3. The step's terminal shows Codex at an empty prompt; the run shows no report and is never interrupted

## Expected

A step whose agent has made no call to MarkView is restarted: after 3 minutes when its terminal is silent as well, after 20 minutes whatever its terminal prints.

## Actual

Silent terminal: interrupted after 20 minutes. Repainting terminal (Codex): never interrupted.

## Environment

MarkView main at 7.58.4 (Debug copy, cockpit-e2e harness with the real codex command), Codex 0.179.0, Claude Code 2.1.353, macOS
