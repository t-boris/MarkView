---
type: bug
id: BUG-175
title: X-Ray modules are wrong - names from a few types, a "chat" blob of unlinked SQL, false commands
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-26
provenance: Created by an AI agent through MarkView
schema: 1
---

# X-Ray modules are wrong

## Summary

On vivaa-platform: a module of 61 files is named "Number" after 4 of its 43 types; "chat, 1,285 functions" is every
file without a resolved link merged into one module and named after the SQL schema `chat`; 997 SQL migration
statements are counted as commands because they live under `scripts/`.

## Root causes

- There is no SQL reader: `.sql` goes through the script symbol scanner and nothing links code to tables.
- Units without links share one module named after its most used member.
- A group takes the opening word three types share, however small a part of the group they are.
- A file counts as shared only when 87 or more files use it (`files / 70`), so a UI kit joins a feature.

## Expected

Shared code is decided by what the code shows, never by a count (Boris, 2026-12-26).

## Fix (8.5.0)

- `SourceSQL` reads schemas; queries and query builders in code are tied to the declaring file.
- `SourceIndexGroups` has no count threshold: a library two other packages declare is a part; a file used from unrelated
  places, or by two parts, that uses none of them is shared code of its package.
- Unresolved code is listed by kind; commands come from shell, shebang, `main` and manifest scripts.
- A word names a part only when most of its typed files carry it; otherwise the assistant names it, in every view.

A live run on vivaa-platform named all 401 parts in 27 s. Not checked: the views in the installed app.
