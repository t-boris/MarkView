---
type: bug
id: BUG-163
title: "Audit and X-Ray read links between files wrongly: missed imports, false violations"
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created by an AI agent through MarkView
schema: 1
---

# Audit and X-Ray read links between files wrongly: missed imports, false violations

## Summary

The Audit's layer check and the X-Ray read the links between files with two different readers, and both are wrong in places. The Audit misses TypeScript imports through `@/` aliases and between workspace packages, so it reports 0 violations where there are some. Both tie Swift names to the wrong file.

## Steps to reproduce

1. Open Audit, Architecture in vivaa-platform: 0 violations
2. Compare with apps/admin-panel/hooks/media-assets-by-ids.ts:6, which imports @/components/media/media-picker-dialog (App logic uses App UI)
3. Open the same screen in MarkView: 'uses Decoder' is reported 7 times against UIStudioGatewayStreams.swift
4. Look at the X-Ray links from Packages/MarkViewCore/Sources to MarkView/: there are 216

## Expected

Every shown link and violation exists in the code. Aliases, workspace packages and Go imports are resolved. A result that covers only a part of the code says so next to the number. The reason of each layer stays available after saving.

## Actual

vivaa-platform: 4816 alias imports and 2742 workspace package imports are not seen; 17 of the alias imports go against the declared layers. broker-fabric: 1126 workspace package imports are not seen, and 1530 Go files are not checked while the screen says 100%. MarkView: 9 of 31 violations are false (7 are the standard Decoder matched to the nested StudioWebSocketCodec.Decoder, 2 are words inside regex literals). X-Ray: 216 links from the Core package to the app, which cannot exist. The reasons the assistant gives for the layers are lost when the layers are saved.

## Environment

Unknown
