---
type: bug
id: BUG-180
title: "Living, Deployment: the scene misplaces things of a real web project"
status: fixing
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

## Cause

Being investigated; see Fix when it is written.
