---
type: bug
id: BUG-193
title: A pull request merged with its own merge message is not seen as a pull request
status: ready
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-30
provenance: Created by an AI agent through MarkView
schema: 1
---

# A pull request merged with its own merge message is not seen as a pull request

## Summary

MarkView decides whether a commit of the default branch came through a pull request by the words of its subject. A pull request merged with a subject of its own is taken for a commit made straight on the default branch, and a project that requires pull requests cannot complete the feature or the bug: "commit abc1234: this project requires a merged pull request".

## Steps to reproduce

1. In a project whose rules require a pull request, merge a pull request with a merge subject of your own (`gh pr merge --merge --subject "Merge PR #N: …"`).
2. Let MarkView judge the delivery of the feature the commits name.

## Expected

The work is a merged pull request: GitHub says which pull request brought the commit.

## Actual

The merge commit is listed as a plain commit and the delivery is incomplete. In the run Boris reported on 2026-12-30 the feature stayed `building` for this reason, and the run's final verification could not pass.

## Environment

MarkView 8.17.1, macOS 27.3

## Cause

`IssueEvidenceCollector.pullRequest(in:)` matches the subject against "Merge pull request #N" and "title (#N)". Everything else has no pull request, whatever GitHub knows.
