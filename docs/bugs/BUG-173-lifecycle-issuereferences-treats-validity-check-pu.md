---
type: bug
id: BUG-173
title: Lifecycle issueReferences treats Validity check pull request mentions as linked GitHub issues, blocking bug completion
status: done
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-26
provenance: Created by an AI agent through MarkView
schema: 1
issues: [603]
---

# Lifecycle issueReferences treats Validity check pull request mentions as linked GitHub issues, blocking bug completion

## Summary

Feature.issueReferences (MarkView/Models/Lifecycle/Feature.swift:353-364) parses incidental pull-request mentions from bug body prose—specifically the "Verified against: ... Merge pull request <number>" line in the Validity check section—as linked GitHub issues. When multiple bugs share the same Validity check baseline commit (pull request 582), IssueEvidenceCollector marks unrelated pull requests (582 and 594) as ambiguous and returns an unknown delivery verdict, blocking in-progress -> done for seven already-fixed bugs: BUG-165, BUG-166, BUG-168, BUG-169, BUG-170, BUG-171, and BUG-172.

## Steps to reproduce

1. Inspect BUG-165, BUG-166, BUG-168, BUG-169, BUG-170, BUG-171, and BUG-172 in the MarkView repository, each of which has a Validity check section recording a baseline merge commit subject referencing pull request 582 and was later fixed in merged pull request 593 (3159ed43) and released in v7.82.0.
2. Call markview_issue_context for any of BUG-165, BUG-166, BUG-168, BUG-169, BUG-170, BUG-171, or BUG-172 and compare with sibling BUG-164 and BUG-167 (fixed in the same pull request 593 and release v7.82.0, without a Validity check section).
3. Observe that BUG-164 and BUG-167 show verified completion with no missing delivery evidence, while BUG-165, BUG-166, BUG-168, BUG-169, BUG-170, BUG-171, and BUG-172 list 582 in GitHub links, report delivery evidence as unknown due to ambiguous pull requests 582 and 594, and refuse in-progress -> done (delivery-evidence missing).

## Expected

A bug report's linked GitHub issues should come only from explicit issue links (front matter fields or explicit issue links intended for that report), never from incidental merge-commit subjects or prose inside the Validity check section (or other non-link prose). Unrelated baseline commit references must not enter sharedNumbers or mark unrelated pull requests ambiguous, so BUG-165, BUG-166, BUG-168, BUG-169, BUG-170, BUG-171, and BUG-172 can resolve their delivery evidence from merged pull request 593 and release v7.82.0 and transition to done.

## Actual

BugReport.load calls Feature.issueReferences(in: [body], front: front) (MarkView/Models/Lifecycle/Feature.swift:353-364), whose second regex matches any body prose containing "issue/issues/gh/epic/pr/pull request" followed by "#<number>". As a result, the auto-generated Validity check line ("Verified against: origin/main @ 3c5ecbf336 (2026-12-25) — Merge pull request <number> ...") causes MarkView to add unrelated baseline merge pull request 582 to issueNumbers on all seven reports BUG-165, BUG-166, BUG-168, BUG-169, BUG-170, BUG-171, and BUG-172. IssueLifecycleCoordinator+Evidence.swift puts 582 into sharedNumbers for all seven, and IssueEvidenceCollector flags unrelated merged pull requests 582 and 594 as ambiguous ("it names only a GitHub issue that more than one feature or bug links", IssueLifecycleEvidence.swift:195). DeliveryEvaluator therefore returns unknown instead of complete, blocking in-progress -> done for BUG-165, BUG-166, BUG-168, BUG-169, BUG-170, BUG-171, and BUG-172 even though merged pull request 593 (3159ed43) and published release v7.82.0 explicitly fix and deliver all seven (while sibling BUG-164 and BUG-167, which have no Validity check section, transitioned to done automatically). Historical records BUG-099, BUG-101, BUG-103, BUG-110, BUG-111, and BUG-129 also picked up stray baseline numbers from their Validity check lines.

## Environment

MarkView native macOS app, lifecycle evidence collection (MarkView/Models/Lifecycle/Feature.swift:353-364, BugReport.swift:43, IssueLifecycleCoordinator+Evidence.swift:28-36, IssueEvidenceCollector.swift:145-160, IssueLifecycleEvidence.swift:190-200). Inspected against origin/main at 79958d87.
