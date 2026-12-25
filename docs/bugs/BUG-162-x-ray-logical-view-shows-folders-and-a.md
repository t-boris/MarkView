---
type: bug
id: BUG-162
title: X-Ray Logical view shows folders and a tangle of lines instead of the parts of the system
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created by an AI agent through MarkView
schema: 1
---

# X-Ray Logical view shows folders and a tangle of lines instead of the parts of the system

## Summary

On a connected project the Logical view is useless: nearly all code lands in one component, which then lists its folders in two columns with every link between them, while planning documents take most of the other components.

Cause: XRayCluster groups folders by imports and co-change with one Louvain pass and no size limit. In MarkView everything is linked to everything, so 61 folders (about 1400 files, 244k lines) become one component, "macOS application". The assistant may only name or merge clusters, not split them. LogicalView lists folders in any component of more than 30 files.

Agreed plan (Boris, 2026-12-24): split an oversized component into meaningful parts, with Models/X and Views/X together; let the assistant split a cluster; one collapsed block for documentation; one aggregated line between parts, details only for the selected part; folders only inside an opened part. Check on MarkView, broker-fabric and one more project with before and after pictures.

## Steps to reproduce

1. Open the MarkView project
2. Open X-Ray and choose Logical
3. Open the application component

## Expected

5-12 named parts of the system, such as Cockpit, QA, UI Studio, X-Ray and Terminals, with readable links between them; documentation is one block.

## Actual

One component with 61 folders in two columns and a tangle of lines; 14 components are feature planning documents.

## Environment

MarkView 7.78.0, project MarkView
