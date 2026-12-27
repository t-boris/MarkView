---
type: bug
id: BUG-176
title: "Claude Code asks about every linked folder when its terminal starts"
status: in-review
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-27
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-27
---

# Claude Code asks about every linked folder when its terminal starts

## Summary

After MarkView restarts, the Claude Code tab of a project with a linked folder stops at a question instead of
continuing: "Adding a new directory: <folder>. This session hasn't worked here before. Is this a directory you
created or one you trust?" with "No, start without it" selected. Boris (2026-12-27): "change it so that Claude Code
does not ask; always confirm".

Root cause: MarkView started the terminal with `--add-dir <folder>` for each linked folder. Since Claude Code 2.1.326,
an interactive session asks before it adds an `--add-dir` folder that it has not been started in and trusted. The
answer holds for one session, so the question returns at every start, and `--dangerously-skip-permissions` does not
cover it. Claude Code has no option that answers it.

Fix: the terminal start passes the linked folders as `permissions.additionalDirectories` in `--settings`. Claude Code
2.1.352 takes such a directory with no question, and the session lists it among its additional working directories
as before. The person linked these folders to the project themselves, which is the consent the question asks for.
Headless calls (`-p`) keep `--add-dir`: they never ask, and their command already has a `--settings` of its own.

## Steps to reproduce

1. Open a project with a linked folder in which Claude Code was never started (broker-fabric with `~/.broker-fabric`).
2. Open a Claude Code terminal in the AI panel, or restart MarkView with one open.

## Expected

Claude Code starts, or continues its conversation, and knows the linked folder.

## Actual

The terminal waits at the question. A Cockpit step or a prompt sent to that tab goes into the dialog.

## Environment

MarkView 8.7.0, Claude Code 2.1.352, macOS 27.3.

## Verification

- A hidden terminal started with the old arguments shows the question; with the new ones it reaches the prompt, and
  the session answers with the folder's path when asked for its additional working directories (Claude Code 2.1.352,
  a plain folder, a git repository with its own `.claude` settings, and `~/.broker-fabric`). The same holds for a
  continued session (`--continue`), which is how a tab starts after MarkView restarts.
- Not covered: a future Claude Code that asks for directories named in settings too. The check above is the one to
  repeat after a Claude Code update that changes this.
