---
type: feature
id: cockpit-runs-to-the-end-the-supervisor-decides
title: "Cockpit runs to the end: the supervisor decides instead of pausing"
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-21
provenance: Created by an AI agent through MarkView from Boris, 2026-12-21, NoDNA Cockpit run 60671FA4-BBB7-4309-9D0E-1F05F016DC6D
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: partial
  Permissions: known
  Failure Scenarios: partial
  Data Model: partial
  Notifications: partial
  Security: partial
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: partial
schema: 1
related: talk-to-the-supervisor-of-a-paused-cockpit
ui_change: yes
priority: critical
updated: 2026-12-21
---

# Cockpit runs to the end: the supervisor decides instead of pausing

## Idea

Problem (Boris, 2026-12-21, NoDNA run 60671FA4, 16 h, 10 of 13 steps): the run stopped three times for the owner (20.12 19:58 Vercel preparation "needs owner permissions", 23:27 backups prerequisite after one recovery, 21.12 06:14 step 11 "needs decisions"), each time waiting hours. Any step report that says "needs approval/decision/input", and a prerequisite that fails after recovery, pause the run for the owner (CockpitRecoveryDecision.pauseForOwner) without asking the supervisor; and the remaining plan can only change through the owner's Accept on a paused run. The third pause was MarkView's own contradiction: features cannot reach done because Cockpit's agents never write the "Feature: <slug>" commit line that MarkView requires.

Goal: a Cockpit run is an autopilot from start to end. The supervisor takes the decisions that today go to the owner, within the controls approved at start, and revises the remaining plan by itself while the run keeps going (add, replace, skip steps), each decision and revision recorded with its reason and reversible. Only two kinds of things wait for the owner, and they never stop the run: what needs an outside login or payment the software cannot do, and (Boris's choice) opening the application to real (non-synthetic) personal data or spending money. Such a step is parked to the end with what it needs; the rest goes on; the run ends with the list of parked items. Cockpit's assignments require the "Feature: <slug>" line so features reach done from merged work. The owner can talk to the supervisor while the run works, and changes apply without stopping. Pauses remain only for the run's own limits (time, fix cycles).

Who: the project owner running Cockpit unattended (NoDNA, MarkView). Scope: Cockpit run execution, supervisor, conversation; not the plan editor.

## Problem

## Scope

## Preview

[Open the HTML preview](preview/index.html)
