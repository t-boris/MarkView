---
type: bug
id: BUG-146
title: A managed Cockpit run loops for hours and cannot reach its release
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-18
provenance: Created by an AI agent through MarkView
related: copilot-cockpit
schema: 1
---

# A managed Cockpit run loops for hours and cannot reach its release

## Summary

A managed implementation run of Cockpit (Product Promotion Desk, feature customer-research-decision-driven-buyer-research-per-product, 2026-12-17/18) worked 568 minutes with 18 fix cycles, was blocked twice at "Build and release", and needed three runs and work outside Cockpit to deliver. Seven defects of Cockpit caused it:

1. The release gate could never open. A fix counts only when verified at exactly the revision delivered (`CockpitReviewFinding.blocks(at:)`), but the plan put "Bump the version" after "Verify the changes again". The bump is a commit, so all 180 findings were verified at c69af73 while the gate looked at fc318a5.
2. Any commit of the feature's records after the re-verification invalidated it the same way.
3. A continued run started again at "Run the tests and the build" and repeated both independent reviews. Each full review of a 16,000-line change reported new findings (47, then 62, then 71), so the run did not converge.
4. The agents of the fix and re-verification steps never received the findings with their ids: the prior results hold only the reviews' summaries.
5. A step report accepts at most 50 finding checks, and checks reported by a re-verification that did not pass as a whole were dropped, so 180 findings needed many failed attempts.
6. A failure typed missing_evidence whose text mentioned lint was answered with lint repairs.
7. A run approved to start at a later step, once interrupted, continued from step 1 and began implementing the feature again.

Also the blocked gate spent the delivery step's repair attempts, none of which can verify a finding.

## Steps to reproduce

1. Build a feature with a Definition of Done that requires a version bump and a release, and start the managed run in Cockpit
2. Let the independent review report at least one finding
3. Let the run go through Fix the review findings, Verify the changes again and Bump the version
4. Watch Build and release

## Expected

After the findings are fixed and verified the run merges and releases. A stopped run continues with the tests and the re-verification, without a second full review, and never before the step it was approved to start at.

## Actual

"Build and release is blocked by review findings without a verified fix or an accepted risk for revision fc318a5c0", although every finding is fixed and verified one commit earlier. Continuing reviews the whole change again and reports dozens of new findings.

## Environment

MarkView 7.57.1 and 7.58.0, run records in product-promotion-desk/.dde/cockpit/runs (B463CA87, DE46A565, 82CD37DE)
