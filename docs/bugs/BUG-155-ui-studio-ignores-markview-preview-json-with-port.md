---
type: bug
id: BUG-155
title: UI Studio ignores .markview/preview.json with "port" and says no web app was found
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-21
provenance: Created by an AI agent through MarkView
schema: 1
---

# UI Studio ignores .markview/preview.json with "port" and says no web app was found

## Summary

Boris, 2026-12-21 (apartment-tracker): UI Studio fails with "No web application with a development server was found. Add .markview/preview.json with its command and port, then try again." although the project has .markview/preview.json with {"command": "PORT=3000 … node server/dev.js", "port": 3000}. The reader (WebAppPreview.configuredTarget) accepts only "ports": [Int]; a file with "port" — the word the app's own message uses — is dropped silently, and the failure then asks for the very file that exists. The format is documented nowhere else; the Browser tab's message says the same.

## Steps to reproduce

1. A project whose server is a plain Node script (no framework MarkView recognises)
2. Add .markview/preview.json as the message says: {"command": "node server/dev.js", "port": 3000}
3. Open UI Studio

## Expected

UI Studio starts the configured command and opens the app on port 3000; a preview.json that cannot be used is named with the reason and the expected format.

## Actual

Failed: "No web application with a development server was found. Add .markview/preview.json with its command and port, then try again."

## Environment

MarkView 7.65.1, project apartment-tracker
