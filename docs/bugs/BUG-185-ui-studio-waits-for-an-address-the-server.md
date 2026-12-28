---
type: bug
id: BUG-185
title: UI Studio waits for an address the server never prints while the server is already listening
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-28
provenance: Created by an AI agent through MarkView
schema: 1
---

# UI Studio waits for an address the server never prints while the server is already listening

## Summary

UI Studio learns the address of the development server it started from two things only: a local URL in the output, or one of the ports it guessed from the script text and the framework defaults. A project whose start script hides the output of the server (a zx script that runs `next dev -p 8080`: zx prints the error stream of its child only) prints no address, and its port (8080) is not among the guessed ones (3000, 3001 for Next). UI Studio shows "Starting `npm start`" for three minutes beside a server that was up within seconds. Reported by Boris on 2026-12-28 with the project (servicing_portal_frontend) and a picture of the screen, MarkView 8.12.0.

## Steps to reproduce

1. Open a project whose `npm start` is `cross-env ... ./scripts/start-local-development.mjs`, a zx script that ends with `next dev -p 8080` run through zx.
2. Open UI Studio.
3. Watch the state line and the output.

## Expected

The application opens as soon as its server listens.

## Actual

The state stays "Starting `npm start` in servicing_portal_frontend". The output ends with the DEBUG MODE note of the script; no address ever appears. `lsof` shows the started process group listening on 8080 (the page) and on 9229 and 9230 (the Node debugger).

## Environment

MarkView 8.12.0, macOS, Next.js 16, zx 8.8.5
