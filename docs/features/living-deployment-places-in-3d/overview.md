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
read on 2026-12-27; its local data, outside calls and the parts of the application were read from the code the same day),
the second one is an invented web shop in a cloud whose pages run in the customer's browser. Double-click an application
or a service (or "Look inside" in the panel) to go inside it.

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

Added after Boris looked at the first preview (2026-12-27: "let me go inside a component or an application; show the
databases, that ours is local, that there are no outside calls, whom we talk to; where the user's browser is, the part of
the application that calls the server must be seen"):

7. **Data is always shown.** Every data store stands on a place: a store of the platform (RDS, a queue) on the platform's
   place, a **local** one (a SQLite file, files on disk, the browser's storage) on the place of the application that uses
   it, marked "local". The verdict says it in words: "Data: state.db, .dde/ files local on A Mac. No database server."
8. **Outside calls are always answered.** Each thing that runs lists whom it calls outside and who calls it, and when the
   code makes no outside call the panel says "No outside calls found in its code" instead of leaving the section out.
   The same for data: "No data store found in its code."
9. **Where the application really runs.** A web page runs on the user's device: the browser is a place of its own
   ("runs on the user's device"), the application stands on it, and the site it is loaded from is a different place.
   Nothing is deployed to that place; it says "loads the application from the site".
10. **Inside an installed thing.** A double click on an application or a service (or "Look inside") replaces the scene
    with its inside: its parts on its own plate (what a caller meets, the logic, what reaches outward), the local data
    beside it on the same place, on the left who calls it, on the right what it calls, each with where it is ("on ECS
    cluster", "outside world"). Every line starts at the part that makes the call, so the API client of a page is seen
    calling the server. "Whole deployment" leads back.

## Where the data comes from

Only from evidence, as the X-Ray rules require. The deployment view before this feature (`ArchitectureStore+Deployment.swift`,
`deploymentMapVersion = "deployment-2"`) already held builders (`job` with its `step`s), packages (`artifact`), shelves
(`external` with a "published to" edge), places (`infra`), installed things (`app`, `service`, `datastore`, `queue` with a
`parent`), and the edges "produces", "published to", "deployed to" and the protocols. Two things are missing and need the
next version of the map (`deployment-3`, one more assistant pass per project, started by itself):

- every installed thing names its **place** (today `relay` and `https` do not say they stand on the same Compose host, and
  a Cloudflare Worker carries its platform only in `tech`);
- every builder names **where it runs** (a workflow runner or a script a person starts).

What the files do not say stays unknown: a thing without a place stands on "place not stated", and no route is invented.

For points 7 to 10 no new reading of the project is needed, the X-Ray already has the facts:

- the **parts** of an installed thing are the components of the Living form that belong to its application (the
  application map, BUG-175: membership by entry points and resolved calls, never by folder);
- **data and outside calls** are the OUT ends of those components (Database, Cache, Data and files, Network and
  processes, Web page, AI), each with the function and the line that makes the call; a data end whose target is a file
  or the browser's storage is local, one whose target is a declared data store of the deployment map is that store;
- **who calls it** are the IN ends and the protocol edges of the deployment map.

What is new in `deployment-3` for them: an installed thing names the application of the application map it is (so that
its components can be found), and a page application names the place it runs on (the user's device) apart from the place
its files are served from. A thing whose application cannot be named has no inside and says so.

## Built (8.9.0, 2026-12-27)

The Deployment mode of the Living tab is the scene of the preview, drawn in the app from the project's own maps
(`markview-living-deployment.js`); the flat board and its styles are deleted. Checked on pictures of the real page for
this repository and for an invented web project, and by a hosted test on a fixture project
(`LivingPageHostTests.testTheDeploymentIsASceneOfPlacesAndAnApplicationOpensToItsParts`).

What differs from the plan above, and why:

- **The application behind an installed thing is matched, not asked for.** `SystemMap.overlay` already matches a drawn
  element to an application or a service by its name or its declaration; the element now carries that name
  (`ArchNode.system`). The assistant is not asked a second time for what the code already answers.
- **Where a builder runs is a link** ("runs on") from the builder to a place, so the other Deployment view keeps its
  pipeline column. A new kind of node, `device`, is the user's browser or phone.
- **A store is local by evidence only**: an embedded one (SQLite) or one the application starts itself. It stands on the
  place of that application, once per application. Any other store without a stated place stands in the outside column
  and says "the files do not say where it is"; it is not put on a place by a guess.
- **What a placed application starts as a process runs on the same place** (the application map's "starts" links). The
  panel says "Started by X as a process, so it runs where X runs."
- **A program reached only as a process (or by Apple Events) is "a program on the same machine"**, not the outside
  world: the verdict and the panel list them apart from outside calls.
- **Files on disk** are one thing per place, from the functions of the Living map that read and write files.
- **Inside an application**: its parts are the modules of its application in the Living map; a call is drawn from the
  part whose function the application map cites, and arrives in the part that serves it (the page receives the lines
  where an application serves, handles commands or subscribes). At most five parts per column are drawn, the rest are
  counted in the panel. A call whose line is in no drawn part starts at the edge of the application.
- **Search, filters and the tools of the form are hidden in this mode**: they act on the bricks of the form.
- **Seen from far, only names are written** (what a thing is made with is in the panel); the names of the lines appear
  when a thing is chosen if there are more than six of them.
- **A map stored before this version** (`deployment-2`) is shown as it is until the analysis makes it again: builders
  stand on "Where it is built: the files do not say" and things without a parent on "Place not stated".

Not built: a part of an application opens in the Living form, not deeper inside this scene; places offer no actions.

## Corrected on a real web project (8.9.1, 2026-12-28, BUG-180)

What exists only for development or tests is not where the program runs: a compose stack stands in a zone of its own in
front of the builders, and the containers a workflow starts for its tests stand on the CI service. A cloud project is a
place and what a script creates there stands on it. A program started as a process stands on the place of the
application that starts it. "Files on disk" needs code that writes a file. The two maps share their names, and an
element drawn from a file that declares one application is that application. Details and what is not solved:
`docs/bugs/BUG-180-deployment-scene-misplaces-things-of-a-real-web-project.md`.

## Open questions

- Answered (Boris, 2026-12-27, "not bad, even interesting"): places on the ground, routes over them, the steps of a
  builder only in the panel.
- Inside an application: is one level enough (application -> its parts), or should a part open further (to its
  functions, as the Living form does)? The plan is one level, and a click on a part opens it in the Living form.
- Should a place offer actions later (open the release page, the deploy buttons of Project Operations)? Not in this step.
