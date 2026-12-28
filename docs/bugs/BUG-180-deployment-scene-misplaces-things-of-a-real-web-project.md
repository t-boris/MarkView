---
type: bug
id: BUG-180
title: "Living, Deployment: the scene misplaces things of a real web project"
status: in-review
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-28
provenance: Created by an AI agent through MarkView from Boris, 2026-12-28 ("read the project and explain the picture")
schema: 1
updated: 2026-12-28
---

# Living, Deployment: the scene misplaces things of a real web project

## Summary

Boris opened the Deployment scene (8.9.0) on a web project of his (a Next.js application on a hosting platform, a backup
job and a small service on a cloud, a compose file for local development, one CI workflow) and asked what the picture
says. Compared with the project's files and its own operations document, the picture is right about the hosting platform,
the browser, the backup job and its route, and wrong or confusing in these places:

1. A service the project deploys to the cloud with a script stands on "Place not stated": the script was never given to
   the assistant.
2. A scheduler job of the cloud stands on "Place not stated" although the script that creates it names the cloud service.
3. The CI service is drawn twice: as the place the workflow runs on, and again under "Runs on" holding the test database
   and the storage emulator of the workflow.
4. The compose file of local development is a place under "Runs on", in the middle of the scene, marked "nothing deploys
   here": it reads as a part of production.
5. Programs the applications only start as a process (a database client) stand in the column of the outside world.
6. "Files on disk" stands on the hosting platform and on the cloud job, although the code there does not keep files.
7. A name is pushed far away from its thing, and a name lies over the caption of the place behind it.
8. (Found while checking the fix on the same project.) The application stands twice: on its hosting platform under the
   name the deployment map gave it, and again on "Place not stated" under the name the application map gave it, so the
   verdict says the files do not state where it runs.

## Cause

Each symptom has its own cause.

1. `ProjectOperationDiscovery` took a script as a deployment file only when a line of it starts with a shipping command.
   The script deploys through a one-line shell function (`g() { gcloud --project=... "$@"; }` and then `g run deploy`),
   so no line matched. A build file named by its suffix (`Name.Dockerfile`) and a second Cloud Build file
   (`cloudbuild-name.yaml`) were not taken either.
2. The prompt of the deployment map asked for the place of a thing only when a file "says where it runs". It never said
   that a cloud project a command creates things in is such a place.
3. and 4. The map had no notion of a place that exists only for development or tests. A compose file and the service
   containers of a workflow were places like any other, so the scene put them under "Runs on".
5. A program reached only as a process is an "external" node of the application map, and the scene drew every external
   node in the column of the outside world.
6. "Files on disk" was drawn for every function the code map marks as touching data. That mark covers database calls,
   so an application that only queries a database got a disk.
7. A name could move three label heights from its thing, the names of things were placed before the captions of places
   created later, and things stood closer together than their names are wide.
8. The two maps are made by two assistant calls and joined by name. The deployment map called the application by a
   longer name, and the join looked only at the name and at the folder of the file an element is drawn from. The file
   it was drawn from (the platform's configuration file) is a declaration of that application and lies in no folder of
   it.

## Fix

- Deployment files: a script is read with its one-line shell functions expanded (`ProjectOperationDiscovery.withShorthands`),
  and build files named by suffix (`.dockerfile`, `.containerfile`) or starting with `cloudbuild` are taken.
- The deployment map is version `deployment-4` (a stored map is made again by the automatic analysis, one assistant
  call for a project). Its prompt says that a cloud project a command deploys to or creates things in is a place and
  that every service, job, schedule, bucket or database created there is a node on it. Every node has a `stage`:
  `development` for what a file declares for work on a person's machine, `test` for what exists only while tests run,
  empty for the rest. The stage is kept with the node as a tag.
- The prompt also lists the applications and services the application map already has, so both maps call one thing by
  one name. The join does not depend on that: an element drawn from a build or deployment file that declares one
  application and no other is that application (`SystemMap.overlay`). A database of local development or of a test run
  is never taken for the service the applications reach in real use.
- The scene has a zone "Development and tests" in front of the builders, in its own colour and with its own legend
  entry. What a workflow starts for its tests stands on the CI service, beside the builders. Neither is counted among
  the places the program ends up in.
- An empty place inside another place that nothing is deployed to (a scheduler of a cloud that only calls the program)
  is drawn as a thing of that place.
- A program the applications start as a process stands on the place of the application that starts it, drawn as a
  wireframe, and the verdict lists it under "Starts programs on the same machine".
- "Files on disk" is drawn only for an application with a function that writes a file (`LivingResources`, a new rule:
  `writeFile`, `os.WriteFile`, `FileManager.createFile`, `open(..., 'w')` and the like). Reading a file keeps nothing.
- Names: the captions of the places are placed before the names of things, a name moves at most two lines, and the
  things of a place stand as far apart as the longest name there needs. Three things stand in two rows.
- The panel of a place names the thing each route puts there ("deploy.sh → deployed to backup job"), instead of the
  same line once for every thing.

## Not done

- The code of the application reaches "PostgreSQL" through a connection string, and the deployment files name the
  hosted database product. Nothing in the repository says they are the same database, so the scene shows both: the
  product in the outside world and "PostgreSQL: the files do not say where it is".
- The application map of that project gives the folder of the development scripts to the backup application, so a
  script started by a person can be shown as used by it. That is a membership question of the application map, not of
  this scene.
- A project analysed before this version shows its old map until the analysis runs again.
- The unused-import analyzer was not run: no import changed.

## Steps to reproduce

1. Open a web project that deploys a second service with a script using a shell function for its cloud command, has a
   compose file for local development and a CI workflow with service containers.
2. Open the X-Ray, Living, Deployment.

## Expected

The picture shows where the program is built, kept and runs, and nothing else under "Runs on".

## Actual

See the Summary.

## Environment

MarkView 8.9.0, macOS 27.3.

## Verification

- `MarkViewCoreTests`: `LivingMapTests.testWritingAFileIsSeenAndReadingOneIsNot`,
  `SystemMapTests.testADrawnThingIsTheApplicationItsFileDeclaresAndATestDatabaseIsNotTheOneInUse`; 460 tests, 0 failures.
- `MarkViewHostedTests`: `EditorHostTests.testScannerTakesDeployScriptsWithShorthandsAndSuffixNamedBuildFiles`;
  `LivingPageHostTests.testTheDeploymentIsASceneOfPlacesAndAnApplicationOpensToItsParts` drives the shipping page with a
  test database on the CI service, a compose place, a program started as a process, a scheduler inside the cluster and
  functions that read and write files, and reads the names, zones, panels and verdict the page shows. The Living,
  X-Ray content, Development, Logical view and project operations suites pass.
- The real path on Boris's project (a local copy, nothing of it is in this repository): the deployment map was made
  three times by the real assistant with the new prompt (21 to 24 seconds each), and the real page was photographed
  each time. All three: ten deployment files found instead of seven; the application once, on the hosting platform;
  the backup job, the second service, the scheduler and the buckets on the cloud project; the compose stack under
  "Development and tests"; the test containers on the CI service; "Ends up in 2 places". Names lying over each other:
  9 of 47 before the layout change, 1 of 42 after (6 pixels).
- The scene of this repository with its stored map was photographed after the change: readable, one name pair touching.
- Debug build, `./tools/tests/run.sh --tier pure` (11 of 11), `./tools/lint/architecture-lint.sh`, SwiftLint ratchet
  (0 warnings), `npm run check:editor` (319 diagnostics in 187 categories, unchanged).
- Not checked: the scene in the installed application on Boris's screen.
