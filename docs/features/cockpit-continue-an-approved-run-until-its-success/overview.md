---
type: feature
id: cockpit-continue-an-approved-run-until-its-success
title: "Cockpit: continue an approved run until its success criteria are verified"
status: backlog
owner: Boris Tsekinovsky
created: 2026-12-07
provenance: "Created by an AI agent through MarkView from MarkView product research, GitHub issue #494"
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
related: reliable-unattended-co-pilot-runs
issues: [494]
---

# Cockpit: continue an approved run until its success criteria are verified

## Idea

An unattended run can hand work back to its owner while a permitted next action remains. Two recovery decisions were reproduced against v7.26.0. With a primary remedy and alternatives A and B, the planner can pause after the primary and A fail even though B and one attempt remain. Given “No credentials are required. The lint check failed.” it can classify the failure as requiring external authorization.

The same gap appears at the end of a plan. The completion verifier can list missing evidence after the workflow has finished advancing steps. Feed actionable items back into the same run while its existing approval and limits allow.

## Problem

## Scope
