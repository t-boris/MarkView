---
type: bug
id: BUG-192
title: A Cockpit run cannot pass final verification after a failed step was replaced
status: ready
severity: critical
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# A Cockpit run cannot pass final verification after a failed step was replaced

## Summary

When a step of a Cockpit run fails and an approved change of the plan replaces it by another step, the failed result of the replaced step stays an unresolved failure of the run. Final verification then fails whatever it reports, and each further change of the step adds one more such failure. Reported by Boris on 2026-12-30: "it went through every step and said fail at the end".

## Steps to reproduce

1. Run a plan whose last step fails once.
2. Accept a change of the remaining plan that replaces the last step by a new one (the supervisor does this by itself when it decides the stop).
3. Let the new last step report every success criterion as met.

## Expected

The run finishes: every criterion is met, and the step that failed is no longer part of the plan.

## Actual

"Final verification failed": the remaining items list "Unresolved failure in <the replaced step>". In a run of this repository on 2026-12-26 the last step reported 7 of 7 criteria met and failed this way; in the run Boris reported, 18 replaced steps were listed.

## Environment

MarkView 8.17.1, macOS 27.3

## Cause

`CockpitCompletionVerifier.collectFailures` goes over every failed result of the run. A failure is resolved when the same step passes later, when a delegated substitution replaced it and the replacements passed, when its QA scenario passed, or when a later step confirms it. A step that a revision removed can meet none of these, so the verdict is `failed` for the rest of the run.
