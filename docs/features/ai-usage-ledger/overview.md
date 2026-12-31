---
type: feature
id: ai-usage-ledger
title: AI usage ledger
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView from Boris, 2026-12-30
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: partial
  Data Model: known
  Notifications: n/a
  Security: known
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: partial
schema: 1
ui_change: yes
priority: high
updated: 2026-12-31
---

# AI usage ledger

## Idea

Every assistant call MarkView makes or starts, and every assistant session in a project folder, is counted in one append-only ledger: tokens (fresh input, cache, output), requests and working time. The person sees what was spent by project, task, model, assistant and type of work (requirements and planning, design, coding, testing, review, fixing, delivery, code analysis, research, documents, conversation), over days, weeks and months, compared with the period before. Today the figures are scattered: a call log nobody shows, labels as free text, the usage chips and Cockpit each reading the assistants logs their own way, and terminal chats counted nowhere by project or task. Boris asked for it on 2026-12-30 and approved the proposal in tasks/todo.md: sessions outside MarkView counted for the project of their folder, the list of types of work, one Not assigned row per project, tokens, requests and time without money, time as a measure and as an axis, the ledger in Application Support keyed by project folder.

## Problem

## Scope

## Preview

[Open the HTML preview](preview/index.html)
