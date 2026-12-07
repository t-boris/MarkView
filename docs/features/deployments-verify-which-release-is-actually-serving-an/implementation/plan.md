---
type: plan
feature: deployments-verify-which-release-is-actually-serving-an
title: "Deployments: Verify the revision serving the target environment"
issues:
  - id: I-1
    title: Resolve the expected revision from GitHub deployments
    summary: Resolve the expected revision and GitHub status from the most recently registered deployment for the configured environment, including deployments in progress. On refresh, select a newly registered deployment for that environment. Verify that deployments for other environments and status updates to older deployments leave the selection unchanged. Return an unknown expected revision when no deployment revision can be established.
    requirements: [REQ-001]
    decisions: [DEC-001]
  - id: I-2
    title: Configure required smoke checks and evaluate each observation
    summary: Let the environment owner select which configured smoke checks are required. Compute the result from the current observation. Any required failure yields Failed, even when another required result is unavailable. With no required failure, an empty selection or a missing current result yields Unknown. A nonempty selection yields Pass only when all required checks pass. Verify that earlier results and checks outside the required set leave the outcome unchanged.
    requirements: [REQ-001]
    decisions: [DEC-003]
  - id: I-3
    title: Probe the running revision and display environment verification
    summary: Obtain the running revision through a configurable read-only version probe. Display the expected revision, selected deployment’s GitHub status, observed running revision, revision comparison, smoke-check result, and observation timestamp on one card for the configured environment. Show an unknown running revision when the probe is unavailable and a mismatch when both revisions are known and differ. Verify the post-dispatch staging case where the latest deployment is selected while staging still serves the old revision.
    requirements: [REQ-001]
    decisions: [DEC-001, DEC-003]
  - id: I-4
    title: Attach qualifying environment evidence to the Cockpit release criterion
    summary: Attach supplementary evidence to the existing Cockpit release criterion only when the current observation has a Pass result, the observed environment matches the run’s target environment, and the observed revision matches both the currently selected deployment revision and the run’s delivery revision. Verify that Failed and Unknown results, environment or revision mismatches, and a Pass for an earlier revision after a new target is selected supply no evidence. Verify that staging serving the new revision supplies evidence on Pass and supplies none on Failed, and that a published release remains sufficient to satisfy the criterion.
    requirements: [REQ-001]
    decisions: [DEC-001, DEC-002, DEC-003]
updated: 2026-12-07
schema: 1
---

# Implementation plan — Deployments: verify which release is actually serving an environment

## I-1: Resolve the expected revision from GitHub deployments

Resolve the expected revision and GitHub status from the most recently registered deployment for the configured environment, including deployments in progress. On refresh, select a newly registered deployment for that environment. Verify that deployments for other environments and status updates to older deployments leave the selection unchanged. Return an unknown expected revision when no deployment revision can be established.

Requirements: REQ-001
Decisions: DEC-001

## I-2: Configure required smoke checks and evaluate each observation

Let the environment owner select which configured smoke checks are required. Compute the result from the current observation. Any required failure yields Failed, even when another required result is unavailable. With no required failure, an empty selection or a missing current result yields Unknown. A nonempty selection yields Pass only when all required checks pass. Verify that earlier results and checks outside the required set leave the outcome unchanged.

Requirements: REQ-001
Decisions: DEC-003

## I-3: Probe the running revision and display environment verification

Obtain the running revision through a configurable read-only version probe. Display the expected revision, selected deployment’s GitHub status, observed running revision, revision comparison, smoke-check result, and observation timestamp on one card for the configured environment. Show an unknown running revision when the probe is unavailable and a mismatch when both revisions are known and differ. Verify the post-dispatch staging case where the latest deployment is selected while staging still serves the old revision.

Requirements: REQ-001
Decisions: DEC-001, DEC-003

## I-4: Attach qualifying environment evidence to the Cockpit release criterion

Attach supplementary evidence to the existing Cockpit release criterion only when the current observation has a Pass result, the observed environment matches the run’s target environment, and the observed revision matches both the currently selected deployment revision and the run’s delivery revision. Verify that Failed and Unknown results, environment or revision mismatches, and a Pass for an earlier revision after a new target is selected supply no evidence. Verify that staging serving the new revision supplies evidence on Pass and supplies none on Failed, and that a published release remains sufficient to satisfy the criterion.

Requirements: REQ-001
Decisions: DEC-001, DEC-002, DEC-003
