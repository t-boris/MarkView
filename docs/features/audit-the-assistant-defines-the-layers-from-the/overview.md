---
type: feature
id: audit-the-assistant-defines-the-layers-from-the
title: "Audit: the assistant defines the layers from the code"
status: backlog
owner: Boris Tsekinovsky
created: 2026-12-24
provenance: Created by an AI agent through MarkView from Owner, dictated 2026-12-24
understanding:
  Problem: unknown
  Target Users: unknown
  Primary Workflow: unknown
  Permissions: unknown
  Failure Scenarios: unknown
  Data Model: unknown
  Notifications: unknown
  Security: unknown
  Analytics: unknown
  Dependencies: unknown
  Acceptance Criteria: unknown
schema: 1
related: project-audit-clean-architecture-and-clean-code-check
ui_change: yes
priority: high
---

# Audit: the assistant defines the layers from the code

## Idea

Problem: the Audit judges architecture by the layers of the project, and the layers it proposes from folder names are often wrong; wrong layers give wrong architecture problems. The owner corrected them by asking an assistant to read the whole code and rewrite audit-rules.json, which worked, and asks why the Audit does not do this from the start. Scope: when a project has no layers (and on request later), the Audit asks the project's assistant to read the code and propose the layers: names, order, pure, folders, with the reason for each; the proposal opens in the layer editor for the person to accept or change, and saving re-checks the project at once. No hand-edited JSON and no manual refresh. Out of scope: changing the code.

## Problem

## Scope
