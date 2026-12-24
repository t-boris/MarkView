---
type: bug
id: BUG-159
title: UI Studio finds no application in a project whose static site is in a subfolder
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-24
provenance: Created by an AI agent through MarkView
schema: 1
---

# UI Studio finds no application in a project whose static site is in a subfolder

## Summary

UI Studio answers "Failed: No web application with a development server was found" in brand-fairbuild, whose site is website/index.html: a static site is recognised only in the project root. In a project with nothing to run (Marketing: Markdown files only) the same "Failed" screen with an npm example reads as a breakage.

## Steps to reproduce

1. Open ~/github.com/brand-fairbuild (static site in website/index.html, no package.json)
2. Open UI Studio
3. It shows Failed: No web application with a development server was found

## Expected

The static site in website/ is served and opened. A project with no web application says so plainly, with what UI Studio needs, and is not shown as a failure.

## Actual

Failed, six times on 2026-12-23 in brand-fairbuild and on 2026-12-24 in Marketing (.dde/studio/session.log).

## Environment

MarkView 7.73.2
