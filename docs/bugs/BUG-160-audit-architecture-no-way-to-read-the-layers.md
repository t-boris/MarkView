---
type: bug
id: BUG-160
title: "Audit Architecture: no way to read the layers again after audit-rules.json changes"
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-24
provenance: Created by an AI agent through MarkView
related: project-audit-clean-architecture-and-clean-code-check
schema: 1
---

# Audit Architecture: no way to read the layers again after audit-rules.json changes

## Summary

The Architecture screen of the Audit has no action that reads the layers again. When audit-rules.json is changed outside the layer editor (by hand or by an assistant), the screen keeps showing the old layers and the architecture problems computed from them. The owner asked for an explicit way to re-read the layers (reported 2026-12-24, on 7.76.0).

## Steps to reproduce

1. Open a project with layers defined in audit-rules.json and open Audit > Architecture
2. Change the layers in audit-rules.json outside MarkView (an editor or an assistant)
3. Return to Audit > Architecture and look for a way to load the changed layers

## Expected

A visible action on the Architecture screen (and a change of the file noticed by itself) reads the layers again from audit-rules.json and re-checks the architecture with them, so the picture and the problems follow the file.

## Actual

There is no such action. The layers shown stay as they were; the only ways around are a full re-check or saving from the layer editor.

## Environment

MarkView 7.76.0, macOS
