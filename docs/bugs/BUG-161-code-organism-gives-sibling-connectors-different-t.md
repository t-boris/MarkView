---
type: bug
id: BUG-161
title: Code Organism gives sibling connectors different types and shapes
status: in-progress
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created by an AI agent through MarkView
related: code-organism-readable-shell-view
schema: 1
---

# Code Organism gives sibling connectors different types and shapes

## Summary

In the Code Organism view, modules of the same kind in one folder get different types. In a `connectors` folder, Telegram and Universal are drawn as Data (cylinder), X and Pinterest as Security (pyramid), and Instagram, LinkedIn and Threads as Adapters & External I/O (capsule).

Cause, read from the code: `OrganismSystemClassifier` scores each module alone and mixes what a module is with what it uses. The parent folder `connectors` gives 5.2 x 0.7 = 3.64 points for Adapters. One file with SQL gives 5.4 points for Data (`scoreStorageAndProcessCode`), and "OAuth" in at least half of the files gives up to 5 points for Security (`scoreSecurityAndOutsideReach`). Either beats the folder. The word "OAuth" also counts inside comments and message texts (`OrganismCodeHints.securityNeedles`).

Proposed fix, not approved yet: (1) a folder that names a kind (connectors, adapters, providers and the like) sets the type of the modules in it; (2) a module there gets another type only when its own name says so, such as `connectors/auth` or `connectors/store`; (3) SQL and OAuth inside such a module are shown as traits in its description and do not change its shape; (4) words in comments and texts do not count. Other projects will change too, so compare the types before and after on several repositories.

## Steps to reproduce

1. Open a project with a folder of similar modules, such as src/connectors with telegram, universal, x, pinterest, instagram, linkedin and threads
2. Open Code Organism and go into the connectors module
3. Compare the shapes and the types on the labels

## Expected

Connectors in one folder have one type, Adapters & External I/O, and one shape. That a connector stores data or signs in with OAuth is said in its description.

## Actual

Telegram and Universal are Data, X and Pinterest are Security, Instagram, LinkedIn and Threads are Adapters & External I/O.

## Environment

Reported 2026-12-24 with a screenshot; MarkView 7.76.0 was installed. The rules were read in the 7.78.0 source and checked against a project with the same connectors.
