---
type: bug
id: BUG-141
title: A bug discussion message re-checks and rewrites the report instead of answering
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-02
provenance: Created by an AI agent through MarkView
related: bug-validity-check-before-analysis
schema: 1
---

# A bug discussion message re-checks and rewrites the report instead of answering

## Summary

The discussion box under a bug report in the right panel's Tasks tab is meant for agreeing on the bug with the assistant before the fix is handed off. Each message instead runs the whole investigation again: a validity check against main (git archive plus an assistant call), then the reply, then a full rewrite of the report (BugValidity.Entry.discuss, FeatureAssistant.discussBug). The reply prompt tells the assistant to recheck the report against the code and hands it the validity note, so every reply restates the same verification ("confirmed on origin/main by code", "no screenshots in the report", "GitHub returned 404") before it answers. It does not tell the assistant to answer the user's questions first, to keep track of what is agreed and what is still open, or to ask the next question. The questions it asks in a reply are not tracked: the question cards come only from the separate rewrite. Answering a question card runs the check and the rewrite too, with no reply at all.

Evidence: vivaa-platform BUG-740, 2026-12-02, from MarkView's ai-calls.jsonl.
- Each of the three messages ran validity (50-61 s), discuss (37-48 s) and the bug analysis (37-54 s). That is about 2.5 minutes and 0.5-0.85 M input tokens per message, 11 Codex calls and about 2.7 M input tokens for the whole conversation.
- The first message was sent while an Investigate run was still rewriting the report (18:59:00-19:00:11 against 18:59:05). The discussion box is not disabled while the analysis runs.
- Boris handed the bug to Antigravity at 19:05:49, before the third reply arrived (discuss 19:05:26-19:06:05). The rewrite then ran from 19:06:07 to 19:06:59 on a report that was already being fixed.
- "Confirm handoff" (the assistant's readiness proposal) shows only when the status is literally "open". A workflow that starts at "reported" (vivaa-platform) or "backlog" (MarkView) never shows it.

## Steps to reproduce

1. Create a bug with New Bug; the report opens and the right panel's Tasks tab shows its investigation and the discussion box
2. Write a message in the discussion box, e.g. a clarification of the expected behaviour and a question to the assistant
3. Watch the panel: "Checking whether the bug still exists on main…" for about a minute, then the reply appears at the bottom of the Discussion section, then "Investigating — reading the code and refining the report…" while the report is rewritten
4. Write a second message: the same three steps run again and the reply repeats the verification of the first one

## Expected

The discussion is a negotiation before the bug is handed off. Each message gets one reply that answers what the user said or asked. The reply then asks the next question that still matters for the fix, or proposes the handoff when nothing does. What is agreed is recorded in the report. The report is not re-verified against main and not rewritten on every message. The handoff does not start while a reply is still being written.

## Actual

Every message (and every answer to a question card) re-runs the validity check against main and rewrites the whole report: three assistant calls, about 2.5 minutes, before the next message makes sense. Replies repeat the same verification instead of moving the conversation on. The assistant's questions are not tracked, and nothing records what was agreed. The fix can be handed off while a reply and a rewrite are still running.

## Environment

MarkView 7.21.9 (installed), Codex gpt-6.2-sol for bug discussion; seen in vivaa-platform BUG-740 on 2026-12-02
