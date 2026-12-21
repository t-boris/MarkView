---
type: feature
id: talk-to-the-supervisor-of-a-paused-cockpit
title: Talk to the supervisor of a paused Cockpit run
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-21
provenance: Created by an AI agent through MarkView from Boris, 2026-12-20, nodna Cockpit run paused at step 12
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: partial
  Data Model: partial
  Notifications: n/a
  Security: known
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
related: copilot-cockpit
ui_change: yes
priority: high
updated: 2026-12-21
---

# Talk to the supervisor of a paused Cockpit run

## Idea

A Cockpit run that pauses for the person (a step needs a decision, an approval, input or an external sign-in) offers only Retry and Open remaining plan; a pause classified "needs approval" in a run without a feature offers no field to answer at all, so the person cannot tell the run "yes to this, change that". Boris met it on 2026-12-20 on a 14-step launch run paused at step 12, a prerequisite listing five decisions only he can make. He asked for a conversation with the run's supervisor on the pause: the supervisor explains, proposes changes to the steps not yet passed, the person agrees, and the run goes on. Scope: paused runs only (a conversation while a run is going is later work); the supervisor may change the remaining plan only with the person's Accept; secret values never enter the conversation.

## Problem

## Scope

## Preview

[Open the HTML preview](preview/index.html)
