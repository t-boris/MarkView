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
updated: 2026-12-28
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

## Not done

- The reported script replaces `NODE_OPTIONS`, so MarkView's Node preload (the scenario's clock inside the server process) is not loaded in that project.
- The page of the reported project was not compiled here: its private packages are not installed on this computer. The run proves that the address is found and the first load starts.

## Cause

The session learned an address from text only: a local URL in the output of the start command, or one of the ports guessed from the script text and the framework (3000 and 3001 for Next). zx prints only the error stream of its child, so `next dev -p 8080` never showed its "Local: http://localhost:8080" line, and 8080 was not among the guessed ports. Nothing asked the system which ports the started processes listen on.

## Verification

- Reproduced on a copy of the reported project started the way the session starts it: the output ends with the DEBUG MODE note, the group listens on 8080, 9229 and 9230.
- `tools/tests/ui-studio-live-run.sh <copy> load` after the fix: the page of the server on 8080 is loaded (Next's own build error page, the private packages are missing); the debugger ports are left out.
- Hosted tests `UIStudioServerPortsHostTests`: a silent server on an unnamed port beside a debugger listener; an API beside the pages; a running server of the project on an unnamed port is reused; the choice of the page port; the debugger flags.
- `ui-studio-lifetime-tests` 38, `ui-studio-session-tests` 17, `qa-web-fault-tests`: 0 failures. Clean Debug build: 0 warnings.

## Fix

PR #633 (merged), released in 8.13.0.

- `WebAppPreview+Processes.swift`: the listening TCP sockets of the process group the session started and of its descendants are read with libproc; a port another project's process also holds is left out (BUG-156).
- A debugger's port is never the page: it is read from the start flags of the process that listens on it (`--inspect`, `--inspect-brk`, `--inspect-port=` in its arguments or in `NODE_OPTIONS`; 9229 when no port is given).
- The choice: a declared or printed port the processes really listen on; else the only port left once the set of ports stands still; else the one port that answers `/` with a page (asked at most once in 10 seconds). None or several: the message names the ports and asks for `.markview/preview.json`.
- A server of the project that already runs is found on any port a process started in the project's folder listens on (`runningServer`). Preview Web App uses the same reading.
- Deleted: `WebAppPreview.projectPorts`, `WebAppPreview.commonPorts`, the probe of guessed ports every fourth round of `awaitAddress`.

## Decision of the owner

Boris, 2026-12-28: read the ports of the processes. The printed URL and the declared ports only help to choose.
