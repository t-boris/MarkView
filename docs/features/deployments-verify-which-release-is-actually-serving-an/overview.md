---
type: feature
id: deployments-verify-which-release-is-actually-serving-an
title: "Deployments: verify which release is actually serving an environment"
status: backlog
owner: Boris Tsekinovsky
created: 2026-12-07
provenance: "Created by an AI agent through MarkView from MarkView product research, GitHub issue #498"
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
related: project-operations-deploy-install-restart-buttons-from-x
issues: [498]
---

# Deployments: verify which release is actually serving an environment

## Idea

After a remote deployment command exits successfully, Project Operations records it as dispatched. A managed Cockpit run can also credit a release from a tag that contains the merge commit. A project owner still needs to know which revision is serving traffic in the target environment.

## Problem

## Scope
