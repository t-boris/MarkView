---
type: bug
id: BUG-149
title: A Cockpit step loses its assignment when the agent CLI opens with a start-up question
status: done
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-19
provenance: Created by an AI agent through MarkView
related: BUG-148
schema: 1
---

# A Cockpit step loses its assignment when the agent CLI opens with a start-up question

## Summary

Cockpit pastes a step's assignment once the terminal has been quiet for 2 seconds after the start command (TerminalSession.pasteWhenReady), without knowing whether the agent's prompt is on screen. Claude Code asks "Trust this folder?" in a folder it has not seen before, also with --dangerously-skip-permissions, and its preselected answer is "No, exit". The pasted assignment goes into that question and is lost; the step then stands with no report. Reproduced on 2026-12-18 with the real Claude Code 2.1.353 in an invisible copy of the Debug app (main, 7.58.3) on a new fixture folder: the step started, nothing was reported for 5.5 minutes, no Claude session was created. After the folder was trusted by hand, the same plan ran to "Every step passed" in 37 seconds. Since 7.58.3 such a step is interrupted after 20 minutes and retried once (BUG-148), which ends the wait but meets the same question again. It matters for every folder Claude Code has not seen: a new project and a new git worktree of a managed run. Not established: that this is what happened in the Product Promotion Desk run of 2026-12-18 (that folder was already trusted).

## Steps to reproduce

1. Create a new project folder that Claude Code has never been started in
2. Open it in MarkView, open Copilot Cockpit, propose and approve a plan whose step is given to Claude Code
3. Watch the step: its terminal shows "Trust this folder?", the run shows no report

## Expected

The step either waits for the agent's own prompt before pasting, or the run pauses at once and says that the agent asks a question in its terminal, naming the question.

## Actual

The assignment is pasted into the question and lost. The step is silent until the silence limit (20 minutes), is retried once with the same result, and the run pauses with "The agent showed no sign of life".

## Environment

MarkView main at 7.58.3 (Debug copy, cockpit-e2e harness with the real claude command), Claude Code 2.1.353, macOS
