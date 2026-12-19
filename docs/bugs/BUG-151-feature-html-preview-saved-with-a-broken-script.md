---
type: bug
id: BUG-151
title: Feature HTML preview saved with a broken script stays empty, and the discussion cannot repair it
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-19
provenance: Created by an AI agent through MarkView
related: required-html-previews-for-ui-features
updated: 2026-12-19
schema: 1
---

# Feature HTML preview saved with a broken script stays empty, and the discussion cannot repair it

## Summary

The assistant generates a feature's HTML preview (preview/index.html + preview.js), and MarkView saves the files without checking that their scripts parse, so the page opens blank. When the person then asks the feature discussion to fix the preview, the discussion turn is read-only: it finds the error, claims the fix was verified and permission received, but nothing can write the file (Codex: `approval request failed`). Seen in nodna: three of the generated previews do not parse (family-contributions-memories-and-corrections preview.js:147 missing ')', roles-and-permissions preview.js:88 missing ')', privacy-controls-for-living-people preview.js:120 unescaped apostrophe).

## Steps to reproduce

1. Open nodna in MarkView 7.60.0, feature family-contributions-memories-and-corrections
2. Open its HTML preview: the page is empty (node --check preview.js: SyntaxError at line 147)
3. In the feature discussion write 'Preview is empty - fix it', then 'Разрешаю записать и починить preview'

## Expected

A generated preview whose script does not parse is never saved as the feature's preview: the assistant gets one repair round with the file, line and error, and if it is still broken the earlier preview stays and the error is shown. The panel and the readiness check show a saved preview whose script does not parse as broken, with the file, line and error, so Update preview can repair it. The discussion side (asking the discussion to fix or change the preview) is BUG-153.

## Actual

The broken preview.js is saved and the preview is blank; the panel and the Ready check accept it (only the link is checked, DEC-004). The discussion answers four times that the fix is verified and blocked by read-only mode / approval request failed, and the preview stays broken.

## Environment

MarkView 7.60.0, project nodna, assistant Codex (read-only sandbox)
