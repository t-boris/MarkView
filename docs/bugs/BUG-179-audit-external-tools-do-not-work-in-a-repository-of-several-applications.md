---
type: bug
id: BUG-179
title: "Audit: the external tools do not work in a repository of several applications"
status: in-review
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-27
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-27
---

# Audit: the external tools do not work in a repository of several applications

## Summary

Boris turned the external tools on in the Audit of a repository that holds several applications (a Swift package in
`apps/…`, JavaScript packages in other folders) and saw:

- jscpd: "not installed", with nothing that says how to get it;
- Periphery: `failed: exit 1: Error: Failed to identify project in the current directory…`;
- ESLint: `failed: exit 2: … ESLint couldn't find an eslint.config.(js|mjs|cjs) file`;
- SwiftLint: 337 errors and 573 warnings in a table, "and it added nothing anywhere".

## Cause

Every tool was run once, in the project folder, and looked for on a short search path; what it reported stayed in the
`tools` field of the run and in the table of the Tools section.

- **One run in the project folder.** Periphery needs the folder of a Swift package (or its own configuration), ESLint the
  folder of its configuration; in such a repository neither is the project folder. The npm tools were looked for only in
  the `node_modules/.bin` of the project folder.
- **A short search path.** A tool installed by `npm install -g` under nvm lies in `~/.nvm/versions/node/<version>/bin`,
  which the Audit never looked in (the assistants' commands are found there since long).
- **Findings were not problems.** The Problems list, the counts, the history, the marks in the code, Ignore, a plan and
  Review are all built from `run.problems`, which only the built-in rules filled.

## Fix

- `AuditTool.plan(in:)` (Core, pure) says where a tool runs, from the project's file list: ESLint in the outermost
  folders that hold an `eslint.config.*` or `.eslintrc*`, Periphery in the folders with a `.periphery.yml` or a
  `Package.swift`, SwiftLint and jscpd in the project folder. A project with nothing for a tool gets the new state
  `notSetUp` with the reason in words ("no ESLint configuration in this project"), not a failure. An Xcode project
  without a `.periphery.yml` is named as not read, with the command that sets it up.
- `AuditToolRunner` runs the tool in every folder of the plan and `AuditTools.merged` makes one result of the runs; a
  folder that failed does not take away what the others gave. The npm tools are taken from the `node_modules/.bin` of the
  folder or of a folder above it; ESLint whose packages the folder names but has not installed says so instead of running
  a foreign copy that cannot load the configuration. Commands are also looked for where the assistants' commands are
  (every installed Node version), and a script gets `node` on its `PATH`.
- What a tool found becomes problems of four new rules (`toolDuplicate`, `toolUnused`, `toolSwiftLint`, `toolESLint`):
  they count, are listed, ignored, planned and fixed like the others, a rule is turned off like any other, and they stay
  through the checks of changed files until the tool runs again. A finding keeps its key while lines move (the tool's rule
  name tells the findings of a file apart).
- Only findings in the project's own files are kept: Periphery builds the package, and SwiftLint then read the downloaded
  packages in `.build` (10,839 findings instead of 910 on the same project).
- A failure gives the tool's own error line, without the system's log lines and with paths of the project.
- The Tools section: a tool that is not installed shows the command that installs it, with Copy; "Applies to" names the
  folders; a tool that is on can always be turned off; the Rules screen says when a tool's rule is not checked.

## Not done

- MarkView still installs nothing (REQ-008): jscpd has to be installed by the person (`npm install -g jscpd`).
- An Xcode project is read by Periphery only with the project's own `.periphery.yml`; MarkView does not guess schemes.
- On the reported project Periphery now runs in `apps/bf-menubar` and fails because the package itself does not build
  with `swift build` there (a Metal shader of a dependency): that is said in its line, and is not MarkView's to fix.
- The built-in results are still shown only after the last tool ended.

## Verification

- Package tests (`AuditReportTests`, 13): the plan for several layouts, the merged result, paths of a run in a subfolder,
  only the project's files, the failure reason, findings as problems with stable keys and a rule that is turned off.
- Hosted tests (`AuditHostTests`, 18): a repository with ESLint set up in `apps/web` and its own copy in that folder's
  `node_modules`: found, run there, two problems in the Problems list that stay through a re-check, go when the rule is
  off, and "not set up" after the configuration is removed.
- The real tools through the fixed runner on a clone of the reported project: SwiftLint 337 errors · 573 warnings (the
  numbers of the report) and 910 problems; Periphery runs in `apps/bf-menubar`; ESLint names the folder whose packages
  are not installed in the clone; jscpd is not on this Mac.
- Not checked: the Tools section and the Problems list on screen in the installed application.
