---
type: feature
id: living-deployment-places-in-3d
title: "Living: deployment in 3D, places and what is installed on them"
status: backlog
owner: Boris Tsekinovsky
created: 2026-12-27
provenance: Created by an AI agent from Boris, dictated 2026-12-27 ("the Deployment mode looks like CI; show in 3D how deployment really happens, from where to where, on which places, and what is installed on them")
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: partial
  Data Model: partial
  Notifications: n/a
  Security: n/a
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: partial
schema: 1
related: project-operations-deploy-install-restart-buttons-from-x
ui_change: yes
priority: high
updated: 2026-12-27
---

# Living: deployment in 3D, places and what is installed on them

## Idea

The Deployment mode of the Living tab is a flat table (WHAT / BUILT BY / ARTIFACT / GOES TO) that reads as a list of CI jobs.
Boris wants to see how deployment really happens, in 3D like the Living form: from where to where, on which places the
program ends up, what is installed on each place, how it talks to the outside world, for any kind of project (a desktop
application, a web application with services, a cloud).

## Preview

[Open the HTML preview](preview/index.html): the first example is this repository as the X-Ray knows it today (real data,
read on 2026-12-27), the second one is an invented web shop in a cloud.

## What the scene shows

1. **Places** are platforms on the ground, in three kinds from left to right: where it is **built** (GitHub Actions, the
   developer's machine), where packages are **kept** (GitHub Releases, a container registry), where it **runs** (a Mac, a
   Docker Compose host, Cloudflare Workers, an ECS cluster). Beyond them stands the **outside world** (other programs,
   the customer's browser, outside services).
2. **What is installed** stands on its place, with a shape per kind: application, service, data store, queue, site;
   builders stand on the place where they run; packages lie on the shelf they were published to.
3. **Routes** fly over the scene with beads showing the direction: a builder makes a package, the package is published to
   a shelf or deployed to a place, where it becomes the thing installed there.
4. **Protocols** are dashed lines between installed things and to the outside world, named (HTTPS, SQL, Apple Events).
5. **The verdict** above the picture says where the program ends up and which places are only declared: a place that runs
   something and that no workflow or script deploys to is drawn dull and says "nothing deploys here".
6. **A click** on a place, a thing, a package or a builder lights its routes and fills the panel: what it is, the file and
   line it is declared in, how it gets there, what is installed there, what it talks to. The steps of a builder are in
   the panel, not in the picture.

## Where the data comes from

Only from evidence, as the X-Ray rules require. Today's deployment view (`ArchitectureStore+Deployment.swift`,
`deploymentMapVersion = "deployment-2"`) already holds builders (`job` with its `step`s), packages (`artifact`), shelves
(`external` with a "published to" edge), places (`infra`), installed things (`app`, `service`, `datastore`, `queue` with a
`parent`), and the edges "produces", "published to", "deployed to" and the protocols. Two things are missing and need the
next version of the map (`deployment-3`, one more assistant pass per project, started by itself):

- every installed thing names its **place** (today `relay` and `https` do not say they stand on the same Compose host, and
  a Cloudflare Worker carries its platform only in `tech`);
- every builder names **where it runs** (a workflow runner or a script a person starts).

What the files do not say stays unknown: a thing without a place stands on "place not stated", and no route is invented.

## Plan

1. Map `deployment-3`: the two fields above in the prompt, the validation and the stored view; a package test on fixtures.
2. `markview-living-deployment.js`: the scene from the payload the page already receives (no new bridge message), built
   with the primitives of the Living form; the side panels, the camera fit and the search keep working as in the form.
3. The flat board (`shipping`, `pipeline`, `board`, `renderNode` in `markview-living.js` and their styles) is deleted in
   the same change.
4. A hosted test on a fixture project (places, installed things, routes, the declared-only verdict, the panel) and
   pictures of MarkView and of a web project before release.

## Open questions

- Is the direction right: places on the ground, routes over them, the steps of a builder only in the panel?
- Should a place offer actions later (open the release page, the deploy buttons of Project Operations)? Not in this step.
