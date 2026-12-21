---
type: bug
id: BUG-156
title: UI Studio in one project opens another project's dev server on the same port
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-21
provenance: Created by an AI agent through MarkView
schema: 1
---

# UI Studio in one project opens another project's dev server on the same port

## Summary

Boris, 2026-12-21 (7.65.2): UI Studio in the nodna window shows apartment-tracker. apartment-tracker's UI Studio started `node server/dev.js` on port 3000; nodna's target is `npm run dev` (Next) with port 3000 and reuseRunningServer = true, so StudioSession.launch took the first port that accepts a connection (WebAppPreview.firstListening) and attached to the other project's server without checking whose it is. The session then prepared a simulation rule for apartment-tracker's GET /api/state and saved it into nodna/.markview/studio/environment.json.

## Steps to reproduce

1. Open UI Studio in project A whose server listens on 3000 (apartment-tracker)
2. Leave it open; open UI Studio in project B whose dev server also uses 3000 (nodna, next dev)

## Expected

Project B's UI Studio shows project B: a server is reused only when it belongs to that project; otherwise B starts its own server and opens the address it prints. Nothing of A is written into B's studio files.

## Actual

nodna's UI Studio shows apartment-tracker's page and saves a rule for apartment-tracker's GET /api/state in nodna/.markview/studio/environment.json.

## Environment

MarkView 7.65.2; apartment-tracker server pid on 127.0.0.1:3000 with cwd /Users/boris/github.com/apartment-tracker; nodna session.log 03:57 "Opening nodna: `npm run dev`" then "Loading http://localhost:3000/"
