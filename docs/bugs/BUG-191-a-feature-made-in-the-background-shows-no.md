---
type: bug
id: BUG-191
title: A feature made in the background shows no progress
status: done
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
regression_of: BUG-188
schema: 1
updated: 2026-12-30
---

# A feature made in the background shows no progress

## Summary

Since 8.15.0 (BUG-188) New Feature, Quick Feature and New Bug are made behind the window. The only sign of the work is a dot of 7 points on the toolbar "+", and a line in that menu whose time ("under a minute", "3 min") is taken when the menu opens. Nothing in the window says that the assistant is alive, what it is doing, how long it has worked or how long such work usually takes. Reported by Boris on 2026-12-30 (MarkView 8.17.1): "I do not see what is going on: whether the process advances, how long it takes. I need some progress shown."

## Steps to reproduce

1. Press + and choose New Feature.
2. Describe a feature and press Create.
3. Look at the window while the assistant works.

## Expected

The window shows each feature or bug that is being made: what the assistant is doing now, which step of the making it is at, how long it has worked and how long this usually takes; it can be stopped from there.

## Actual

The sheet closes and the window looks as if nothing were happening. A small dot sits on the + button; the menu under it names the item and a time that does not move.

## Environment

MarkView 8.17.1, macOS 27.3

## Fix

Pull request #645, version 8.18.0 (released 2026-12-30 as v8.18.0). Each feature or bug that is being made has a line under the top bar (`IntakeMakingsStrip`), seen from every tab: the kind and the first words of the request, the step ("Step 1 of 2 · Writing the specification"), what the assistant does now with its name and model, a clock that runs, how long such a call usually takes (`AICallLog.usualSeconds`: the median of the recent calls of this work that ended well, this project calls when it has three, else every project), and Stop while the assistant call runs. A thin line under it fills with the steps done and the usual time of the running one. One that was not made stays as a line with the reason, Open Again and Dismiss. The steps are the real ones (`FeatureAssistant.intakeSteps`; `newFeature` and `newBug` tell the step they reach). The dot on "+" and the list in its menu are deleted.

No percentage is shown: nobody knows how long a call will take.

Checked: hosted tests on the flow path; the strip drawn off screen in three widths; the real app with the real assistant through the invisible probe. Not checked: a person looking at it in the installed app, and a making that takes minutes on a large project.

## Cause

BUG-188 (8.15.0) closed the sheet with Create and left, as the only sign of the work, a dot of 7 points on the toolbar "+" and a line in its menu whose time is taken when the menu opens. The data for a real progress was in the app and not shown: the live activity of the assistant call, its start, its assistant and model, and the log of past calls with their seconds.
