---
type: bug
id: BUG-186
title: X-Ray reads AI, a database and a cache from words, so a project without AI shows AI
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-28
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-28
---

# X-Ray reads AI, a database and a cache from words, so a project without AI shows AI

## Summary

The Living view marks a function as touching AI, a database or a cache when one of its lines matches a word list (`LivingResources`). One alternative of the AI list is `\w*(?:LLM|Llm|_llm)\w*`, and INSTALLMENT contains LLM: in servicing_portal_frontend, a loan servicing front end with no AI, all 193 matching lines are INSTALLMENT(S) and ENROLLMENT, and the picture shows "AI · 39". The same picture shows "Database · 1" from the word `database` and cache entries from the names `memoizedHeaders` and `memoizedRows`. Reported by Boris on 2026-12-28 with the project and a picture; his rule of the same day: never decide a type by the name alone, and never by a substring.

## Steps to reproduce

1. Open servicing_portal_frontend.
2. Open X-Ray, Living, Living form.
3. Read the OUT side.

## Expected

No AI: the project calls no model. A database or a cache only where the code uses one.

## Actual

"AI · 39" with mock data constants such as `applicationV2.application` listed under it; "Database · 1"; cache entries named after `useMemo` values.

## Environment

MarkView 8.12.0

## Verification

- The Living map of the reported project (blocks that touch the resource, before -> after): AI 78 -> 0, Database 1 -> 0, Cache 11 -> 2 (the two use React's `cache`, imported from `react`).
- MarkView itself: AI 1115 -> 11 (the six places of the app that hold a service address or send `session/prompt`, the rest are fixtures), Database 512 -> 140, Cache 457 -> 4. Reading the map of MarkView: 9.9 s -> 9.5 s.
- Package tests `LivingResourcesTests` on the path of the view (index, map, classify): words inside names say nothing (INSTALLMENT, ENROLLMENT, a person named Claude, `memoizedRows`, `database`, `llmFlag`); an SDK, a client kept in `self`, a service address, a local model port, an assistant's program, a request of the protocol; a database followed from the file that opens it to the files that use it; Go, Rust, Swift and Python; a project file named like a library; a scenario that reaches a model. 471 package tests, 0 failures.

## Decision of the owner

Boris, 2026-12-28: AI, Database and Cache are read from the facts of the code. "Never decide a type by a name alone, and never by a substring."

## Cause

`LivingResources` marked a block as touching a database, a cache or a model when one of its lines matched a list of words. The list for a model held `\w*(?:LLM|Llm|_llm)\w*`, itself a patch for an earlier false hit (`fillMode`); `INSTALLMENT` and `ENROLLMENT` contain `LLM`. The lists for a database and a cache held the words `database` and `cache` themselves. `SourceEffects` repeated a shorter list for the kind and the role of a block. MarkView's own names (`AIOperation`, `CLICompletion`, `mcp…`, `codex…`) stood in the rule for every project.

## Fix

Released in 8.13.0.

- `LivingResources.swift`: a block touches a resource when its lines use a name its file's imports bind to a library of that kind, or a name the file gives to what such a library makes (`const db = new Pool()`, `self.client = Anthropic()`, a field of a Go structure), also through the files of the project that import that name (as far as three files, barrels included); hold an SQL statement; name the address of a model's service (the whole host, or the name the file gives to it); send a request of an assistant's protocol (`session/prompt`); or start an assistant's program (a start call of the language with the program as its first string).
- `ResourceLibraries.swift`: the libraries by the exact name their ecosystem registers (npm package, Python module, Go import path, crate, Swift module, C header, gem). A project file of the same name is not a library: the index says which import leads outside the project.
- `SourceEffects`: no word says "a model". The kind `ai` and the deciding system are given to a block by the same reading.
- `EntryScenarios` reads its touches with the names of the file, through the same reader.
- Deleted: the word rules for AI, Database and Cache; MarkView's own names in them; `localStorage` and `sessionStorage` as a cache; `memoiz…` as a cache.

## Not done

- A project's own wrapper around a model is not seen: MarkView starts its assistants through `provider.binaryName` and its own `Subprocess`, so the blocks that call `AIOperation` or `CLICompletion` are no longer "AI". Open for the owner: let a project declare its own contact points.
- Still decided by words, counted and left as they are (outside the approved scope): the Security group, the kinds, roles and layers of `SourceEffects`, `OrganismFunctionExtractor`, the Neon and MCP checks of the deployment discovery.
- Java, Kotlin, C# and PHP have no import reader: there a database shows only by an SQL statement.
- Not looked at in the installed app.
