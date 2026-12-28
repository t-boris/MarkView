---
type: bug
id: BUG-182
title: "X-Ray: the Deployment tab does not show what the Deployment scene works out"
status: in-review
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

## Fix

- The computation left the scene's script: `markview-deployment-model.js` reads the stored view, the application map and
  the code map into one model (places by zone, what stands on each, packages, routes, who talks to whom). The scene
  draws from it as before.
- The tab draws the same model (`deploymentDrawing` in `markview-architecture-deployment.js`): a place is a box and
  what stands on it is inside; a builder stands on the place it runs on with its steps. The columns are named as the
  zones of the scene and stand in the order of the way: Built on, Packages, Kept in, Runs on, Outside world,
  Development and tests. A thing the stored view has keeps its id, so its card, its rating, the operations and a
  focus on it work as before.
- A place nothing is shipped to says "nothing deploys here", the place of a provider "provides what stands here",
  a program started on the same machine and the files on disk stand on the place of the application.
- The files an application writes are only in the code map of the Living form. The tab asks for it by itself
  (`A.living.codeMap`) and is drawn again when it arrives; the form stays hidden.
- The card of a builder says where it runs by its place; the card of a thing says what it stands on.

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

Hosted `LivingPageHostTests.testTheDeploymentIsASceneOfPlacesAndAnApplicationOpensToItsParts`: on one project the tab
and the scene are both read; the tab has the six columns, each place with what stands on it, the same links, and it
asks for the code map when it is opened before the Living form ever was. `CodeArchitectureHostTests` (cards, ratings
and operations of the tab) pass unchanged.

