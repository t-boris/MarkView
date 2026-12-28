---
type: bug
id: BUG-182
title: "X-Ray: the Deployment tab does not show what the Deployment scene works out"
status: new
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-28
provenance: Created by an AI agent through MarkView from Boris, 2026-12-28 ("should the Deployment tab not reflect what we worked out in the deployment?")
schema: 1
updated: 2026-12-28
---

# X-Ray: the Deployment tab does not show what the Deployment scene works out

## Summary

The flat Deployment tab and the Deployment scene of Living are drawn from the same stored view, but the scene works
more out in its own script (`model()` in `markview-living-deployment.js`) and the tab draws the view as it is. On the
same project the tab shows, unlike the scene:

- the test containers of the CI service and the compose file of local development among the targets, like production;
- the machine of the person and the cloud build service as targets, although things are only built there;
- programs an application starts on its own machine (a database client, git) among the outside services;
- no "Files on disk".

## Cause

Two drawings, one computation that only one of them has.

## Fix (planned)

One model for both drawings: the computation leaves the scene's script and both the scene and the tab draw from it. The
tab keeps its columns (ways of shipping, artifacts, where it runs, data and outside services).

## Steps to reproduce

1. Open a project with a CI workflow that starts test containers and a compose file for development.
2. Compare X-Ray, Deployment with X-Ray, Living, Deployment.

## Expected

Both say the same about where things are built, where they run and what is only there for development or tests.

## Actual

They differ in the four ways above.

## Environment

MarkView 8.10.0.

## Verification

Pending.
