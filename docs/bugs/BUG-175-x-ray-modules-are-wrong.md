---
type: bug
id: BUG-175
title: X-Ray modules are wrong - names from a few types, a "chat" blob of unlinked SQL, false commands
status: done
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

## Fix, part 2 (8.6.0): the top level is the applications

After 8.5.0 the top level still showed hundreds of code parts and no applications (approved by Boris 2026-12-26).

- A system map is read from build and deployment declarations: applications, libraries, services, and what each
  application serves, calls, publishes, subscribes to, reads, writes and starts. Every end cites a line, the app checks
  the line against the file, and links are derived from the ends, not asked for. SQLite is also found by its import.
- Living 3D keeps its look; its top-level bodies are the applications and shared libraries. Code of no application is
  listed as "Outside the applications". Test code is left out.
- Living has a new "Applications" mode: applications, the message broker, data, outside services and the links, with a
  card that cites the lines and leads to the code.
- Logical and Deployment take applications, services and links from the same map.

## Fix, part 3 (8.6.2): what a first reading passes over

A single reading of a large application misses some of what it does, and which part differs from run to run.

- After the first reading the app looks in each application's code for a broker listener no receiving end cites, a
  line that names a subject another application reports, and a line that names the tool of an outside product no end
  reaches. Those lines are asked about once more.
- A pair of applications that only shares stored data is now drawn in Logical and Deployment, and counted apart.
- What programs publish to is a broker, and a tool is named by its product.
- Logical no longer lists test code as capabilities, lays applications out by their links, and keeps documented
  features in one closed box.

Checked by running the whole analysis with the real assistant on copies of three repositories, against a separate read
of each one's code:

| Repository | Applications | Links between applications |
|---|---|---|
| vivaa-platform | 8 of 8 | 22 of 22 |
| broker-fabric | 20 of 20 | 72 of 72 pairs |
| MarkView | 6 of 6 | every connection of the reference |

## Fix, part 4 (8.6.3): a repository nothing was tuned on

A run on a fourth repository (nodna: a web app, a backup job and a journal service) showed no sharing of data at all.

- A copy of a whole database reads everything written to it, and two paths in one bucket meet.
- A variable's value is taken from the deployment files, and a hosted address names the application it belongs to.
- A library's tools are asked about once; command names written as enumeration cases are seen.
- Another application's address variable is asked about; an address only mailed to a person connects nothing.

| Repository | Applications | Links between applications |
|---|---|---|
| nodna | 3 of 3 deployed | the direct call and the shared data of a separate read |
| vivaa-platform | 8 of 8 | 22 of 22 |
| broker-fabric | 20 of 20 | 72 of 72 pairs |
| MarkView | 6 of 6 | every connection of the reference, analysis tools listed |

8.6.4: a later run lost SwiftLint and Periphery, named on one line with jscpd and ESLint; a confirmed line now stands for
every tool it lists. Results differ between runs of the assistant: this is not solved in general.

Operator command line scripts of nodna are not shown as applications. The last wording change was checked on
vivaa-platform only.

Limits: the reading is done by an assistant, so another run can differ; a link the code takes from data (a subject or
host built at run time) is not drawn; not checked in the installed app.

## Fix, part 5 (8.6.5): large projects got neither names nor a map

In broker-fabric and vivaa-platform (over 5,000 source files) every unnamed part stayed "Around <Type>" (66 of 81 and
45 of 136) and no application map was built: the automatic run stopped at the size cap before both. The earlier live
checks forced the run, so they did not see it.

- The size cap holds back code analysis only (DEC-003 of automatic-code-architecture, amended): part names and the
  application map are read for a project of any size, when it is opened.
- Names are asked before the map, so they appear without waiting for it.
- The index is read back off the main thread after naming.

Open: the application map of a large project takes 10 to 15 minutes the first time, and links appear only when every
application was read. The assistant that reads it is the project's own choice; the reference checks above were made
with Claude only.

## Fix, part 6 (8.6.6): slow opening and a slow application map

Measured on a copy of this repository (93,000 links in the index), before and after:

| Step | Before | After |
|---|---|---|
| Stored snapshot on screen, index already in memory | 5.5 s | 0.1 s |
| Building the data the page draws | 18.7 s | 1.7 s |
| Building the Living map | 25 s | 6.6 s |

- The Code view asked for the layer of every file of a part once per file of that part. Each layer is read once now.
- The views no longer wait for the entry points to be followed through the code; the panel says they are being read.
- The Living map compiled a pattern and searched the whole file for every class, and read its blocks one by one. Type
  lines are read once per file and blocks side by side. The map is the same, compared on this repository.
- The links of each application are saved and shown as soon as it is read, and the code is analyzed while the map is
  still being read. The stage of the map says how many applications are done.

Loading only the open view was approved and not done: the measurement showed that the size of the data was not the
cause (parsing and drawing 60 MB takes 0.5 to 0.8 s), so it would save about a second.

Open: the first read of a 1.3 GB index from disk takes about 7 s (1.6 s once the system has it in memory). Not checked
in the installed app.
