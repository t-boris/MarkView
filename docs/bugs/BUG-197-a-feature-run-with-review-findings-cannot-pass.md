---
type: bug
id: BUG-197
title: A feature run with review findings cannot pass final verification
status: ready
severity: critical
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# A feature run with review findings cannot pass final verification

## Summary

A Cockpit run made for a feature keeps the findings of its review steps. A finding is fixed, a re-verification step confirms the fix at the revision of the branch, and merge and release are allowed. At the end of the run the fix counts as unresolved again, because the revision is another one by then: the merge commit, or the commit of the release. Final verification lists every finding as "Unresolved review finding", and no step after the merge can verify them again. Found on 2026-12-30 in the run Boris reported: "it went through every step and said fail at the end".

## Steps to reproduce

1. Run a plan for a feature with a review, a fix, a re-verification, a pull request, a merge and a final verification.
2. Let the review report a finding, the fix step fix it and the re-verification confirm the fix.
3. Let the last step report every success criterion as met.

## Expected

The run finishes: the finding was fixed and its fix was verified before the merge.

## Actual

"Finished incomplete": "Unresolved review finding R1". In the run Boris reported, 25 fixed and verified findings were listed at each of 17 final verifications. No saved run made for a feature has ever finished (0 of 14 over all projects; the 11 finished runs are all runs without a feature).

## Environment

MarkView 8.17.1, macOS 27.3

## Cause

`CockpitCompletionVerifier.reviewGaps` asks `blockingFindings(at:)` for the revision of the last step that recorded one. That question belongs to merge and release ("is every fix verified at the revision that would be published"), where the gate also knows which revisions hold the same source and sends the run back to re-verification. At completion there is neither, and the revision has always moved.
