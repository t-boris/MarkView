---
type: bug
id: BUG-143
title: A stopped Cockpit run can never continue from the step it stopped on
status: in-progress
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-17
provenance: Created by an AI agent through MarkView
schema: 1
---

# A stopped Cockpit run can never continue from the step it stopped on

## Summary

Stop ends the run but leaves the step that was running marked "running", not "interrupted". The run screen offers "Retry step", "Skip to step" and "Edit plan & continue" only for an interrupted step, so a stopped run shows nothing but "New plan": the person has to plan the whole goal again, although the passed steps are kept in the record and in the checkout. The retry and skip actions also refuse every run that is not running or paused, so a stopped run could not use them even if they were shown.

## Steps to reproduce

1. Start a Cockpit run whose step takes long (pickup-sim, 2026-12-17: step 4 of 11, an Antigravity agent silent for 72 minutes)
2. Press Stop while the step runs
3. Open the stopped run

## Expected

The step that was running is interrupted; the stopped run offers Retry step N, Skip to step N+1 and Edit plan & continue, keeping the passed steps. Runs stopped by earlier versions can continue too.

## Actual

The step stays "running", the run shows "Stopped" with no way to go on; only "New plan" remains.

## Environment

MarkView 7.54.4, macOS 27.2, project pickup-sim
