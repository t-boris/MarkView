---
type: bug
id: BUG-194
title: Cockpit reads the cause of a failed step from the words of its report
status: ready
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# Cockpit reads the cause of a failed step from the words of its report

## Summary

A step that fails may name its cause (`failureCause`). Where it names none, and in some places where it does, Cockpit reads the cause from the words of the report. A report that mentions a confirmation, a token or a sign-in becomes "needs an outside login", and a report that mentions CI, lint, checks or "pending" starts a CI or lint repair.

## Steps to reproduce

1. Let the last step of a run fail with a report in which the owner must confirm something, or that says "13 checks passed, lint 21 of 21".
2. Look at the pause card, or at the recovery attempt that follows.

## Expected

The card shows what the step said it needs. A repair of CI or lint starts only when the step says that CI or lint failed, or when the plan's CI step failed.

## Actual

- The card reads "Complete the required authentication for <step title> (<first line of the report>) and retry." Two runs of other projects stand on this text; one of them had named its cause as `needs_input`.
- Every failed final verification of the run Boris reported on 2026-12-30 was followed by a recovery attempt that asked to inspect and rerun CI, or to fix lint, with nothing to fix.

## Environment

MarkView 8.17.1, macOS 27.3

## Cause

`CockpitRecoveryPlanner.requiresExternalAuthorization` (patterns over the text of the report) is asked by the recovery planner, by post-verification and by the pause card for an untyped cause, `other` and `needs_input`. `isCIGap` (`referencesCIOrChecks`), `transientCIRemedy`, `buildOrTestRemedy` and `isLintSignal` read words of the report for an untyped cause.
