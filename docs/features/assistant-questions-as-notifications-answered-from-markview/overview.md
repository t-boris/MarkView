---
type: feature
id: assistant-questions-as-notifications-answered-from-markview
title: Assistant questions as notifications, answered from MarkView
status: backlog
owner: Boris Tsekinovsky
created: 2026-12-24
provenance: Created by an AI agent through MarkView from Owner, dictated 2026-12-24
understanding:
  Problem: unknown
  Target Users: unknown
  Primary Workflow: unknown
  Permissions: unknown
  Failure Scenarios: unknown
  Data Model: unknown
  Notifications: unknown
  Security: unknown
  Analytics: unknown
  Dependencies: unknown
  Acceptance Criteria: unknown
schema: 1
ui_change: yes
priority: high
---

# Assistant questions as notifications, answered from MarkView

## Idea

Problem: an assistant working in MarkView sometimes needs to ask the person something or report how it is going, and some assistants run in the background with no visible terminal, so the question is never seen and the work waits or guesses. Scope: one notification mechanism in MarkView: an assistant (a visible terminal, a Cockpit step, or a background call such as the Audit or a presentation being generated) can post a question or a progress note; MarkView shows it as a notification in the window (and as a system notification when the window is not in front), the person answers there, and the answer is delivered back to that assistant, including one that has no terminal. Also: long background work reports from time to time that it is alive and what it is doing. Open: which assistants can receive an answer without a terminal, the MCP tool an assistant calls to ask, how long a question waits, what happens to a question nobody answers.

## Problem

## Scope
