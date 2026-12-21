---
type: bug
id: BUG-154
title: X-Ray Find flows finds nothing
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-21
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-21
---

# X-Ray Find flows finds nothing

## Summary

Boris, 2026-12-21: "Find flows" in X-Ray's Process view finds nothing, after several attempts. Evidence in the project databases: the last saved flow catalog in any project is from 2026-12-05 (MarkView, product-promotion-desk 2026-12-04); since then no attempt saved a catalog, not even an empty one. In the noDNA project X-Ray has never saved an architecture snapshot (arch_nodes 0, arch_meta empty) although its structural index exists (118 modules, 2581 symbols), so the Process view has nothing to search. Boris also asked to check that X-Ray as a whole works.

## Steps to reproduce

1. Open a project with source files in MarkView
2. Open X-Ray (⌘4) and switch to Process
3. Press Find flows and wait

## Expected

Up to eight main flows of the scope are listed, each with a question to trace and an entry in the source; the list is saved and shown again later.

## Actual

The assistant answers with flows (6 and 8 in the cached answers of 2026-12-20), but discovery discards the whole answer when one flow cites an entry range running past the end of its file (for example lines 21-120 of a 72-line file), shows "The cited lines no longer exist. Refresh the process map." and saves nothing.

Cause: ProcessDomain.discover checked every flow with ProcessGraphSource.snippet, which refuses a range ending after the file, and threw on the first one. Fixed in 7.65.1 (PR #549): a flow is kept when its entry touches the scanned code of the scope (Boris: it need not lie wholly inside the code, it must touch it); the part inside the file is saved, and a flow that does not touch the code is left out on its own.

noDNA: X-Ray had simply never saved a scan there; the scan of a local copy of its sources builds the map (776 files), so nothing is broken in the scan itself.

## Environment

MarkView 7.64.0 (installed), macOS; projects noDNA and others
