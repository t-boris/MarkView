---
type: bug
id: BUG-154
title: X-Ray Find flows finds nothing
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-21
provenance: Created by an AI agent through MarkView
schema: 1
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

Nothing is found; no catalog is saved (cause under investigation).

## Environment

MarkView 7.64.0 (installed), macOS; projects noDNA and others
