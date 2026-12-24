---
type: feature
id: audit-ai-readiness-of-files-and-modules
title: "Audit: AI readiness of files and modules"
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-23
provenance: Created by an AI agent through MarkView from Owner, 2026-12-22, in the session that finished Project Audit stage 5
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: partial
  Permissions: n/a
  Failure Scenarios: partial
  Data Model: partial
  Notifications: n/a
  Security: partial
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: partial
schema: 1
related: project-audit-clean-architecture-and-clean-code-check
ui_change: yes
priority: medium
updated: 2026-12-23
---

# Audit: AI readiness of files and modules

## Idea

Problem: the Audit tab says where a project is unhealthy for people, but not where it is expensive for an AI assistant to work. An assistant reads files whole, edits by exact text, finds code by name and checks its work with tests; a file that is too large to read in one go, a function with repeated lines, a type name declared twice, a file with no word about its purpose or no test beside it each make the assistant slower and more often wrong. The owner asked (2026-12-22): can the analysis say which components or files are easy or hard for AI, and what would speed the work up (annotations, splitting long files, something of that kind).

Who needs it: the owner of a project opened in MarkView who has assistants do most of the changes and wants them to be faster and more often right.

Scope: an AI readiness section in the Audit tab, measured with the run and with no assistant call. Per file: its size in tokens against what an assistant reads in one go, how many other files have to be read to change it, long functions and repeated lines, names that are not unique, whether its purpose is stated, whether a test names it. Per project: whether the instructions file for assistants exists and names the repository map and the build and test commands, and whether generated files reach the assistant. The result is a ranked list of the files that cost an assistant most, each with its reasons, and recommendations as findings (split the file, state its purpose, add a test, rename the duplicate) that take the same three choices as every other finding. Whole project, module and pull-request scope as the rest of the audit.

Out of scope: changing any file without the person's choice; a claim that the score predicts the speed of an assistant (it is a set of stated heuristics; comparing it with real run durations is a later question).

## Problem

## Scope

## Preview

[Open the HTML preview](preview/index.html)
