---
type: bug
id: BUG-145
title: An agent terminal's tab keeps the old model after /model inside Codex or Antigravity
status: in-progress
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-17
provenance: Created by an AI agent through MarkView
related: BUG-144
schema: 1
---

# An agent terminal's tab keeps the old model after /model inside Codex or Antigravity

## Summary

The AI panel tab names the model its agent runs ("Codex · gpt-6.3-astra"). When the model is switched inside the session (/model in Codex or Antigravity), the tab keeps the old name, so it no longer shows the model actually running. Only Claude Code tabs followed such a switch: the rename was tied to the live model switch MarkView has for Claude alone. Codex and Antigravity name the running model in their own session logs (Codex: each turn's turn_context; Antigravity: each model step of the conversation transcript), and MarkView already reads those logs for the "working —" status, but matched them by folder only, so two tabs in one folder could mix up.

## Steps to reproduce

1. Open a Codex (or Antigravity) terminal in the AI panel; the tab reads "Codex · <model>"
2. Inside the session, type /model and pick another model; send a message so the next turn starts
3. Look at the tab title

## Expected

The tab shows the model the agent runs now, exactly as when the model is changed with the toolbar button.

## Actual

The tab keeps the model it was opened with (Claude Code tabs were the only ones that followed a /model switch).

## Environment

MarkView 7.55.1, macOS; Codex CLI (codex-tui), Antigravity CLI (agy)
