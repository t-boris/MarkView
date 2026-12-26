---
type: bug
id: BUG-169
title: X-Ray Code overview loses its layered layout
status: done
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
questions:
  - id: BQ-1
    text: Что именно перестало отображаться в Code?
    why: На снимке часть слоёв видна. Уточнение поможет понять, проверять ли раскладку, состав графа или раскрытие вложенных слоёв.
    options:
      - label: Слои в одну строку
        text: Слои видны, но вместо вертикальной схемы выстроились в одну строку.
      - label: Пропали слои
        text: В общем виде исчезли конкретные слои, которые раньше были видны.
      - label: Пропали вложенные слои
        text: Верхние слои видны, но при раскрытии больше не появляются вложенные.
    status: answered
    answer: Пропали слои. В общем виде исчезли конкретные слои, которые раньше были видны.
  - id: BQ-2
    text: Можешь назвать хотя бы один исчезнувший слой и проект, где он раньше был виден, или прислать снимок прежнего общего вида?
    why: "Это даст конкретный пример для приёмки: можно будет проверить, что исправление вернуло сам слой, а не только изменило раскладку."
    status: open
issue: "#588"
schema: 1
issues: []
updated: 2026-12-26
---

# X-Ray Code overview loses its layered layout

## Summary

The reporter says specific architectural layers disappeared from the X-Ray → Code root overview. The validity check at origin/main 3c5ecbf336 remains inconclusive for that disappearance. Source inspection confirms that mixed layer and component roots can bypass the stacked layout without removing layer nodes, and that viewport clipping can omit root nodes from the rendered overview. The affected analysis and a prior reference are needed to establish what happened to the reported layers.

## Steps to reproduce

1. Open the affected project at the reported revision with its saved X-Ray analysis. Preserve that analysis and reproduce the “Previous analysis” state if needed.
2. Open X-Ray → Code and return to the root overview. Compare the visible root layers with the prior overview or the list of missing layers.
3. For each missing layer, check for its node and child relationships in the full Code payload and compare them with the nodes rendered in the overview. Record whether the overview is clipped and whether layers appear as stacked bands.
4. Open each affected layer that is visible or reachable through diagram navigation. Check that its components and nested layers are accessible.

## Expected

The Code root overview shows the previously visible layers supported by the project's source-backed hierarchy as stacked bands, with cross-cutting layers alongside where present. Opening each restored layer exposes its components and nested layers according to that hierarchy.

## Actual

The reporter says specific layers that previously appeared in the Code root are now missing. The attached screenshot shows several remaining groups, including Data & storage, Domain logic, Unclassified code, and Presentation, arranged in a horizontal strip with standalone components labeled “Previous analysis”. The screenshot cannot establish which layers disappeared or whether their children remain reachable.

## Environment

MarkView on macOS, X-Ray → Code root overview. The affected app build, macOS version, and project revision are unknown. The screenshot's “Previous analysis” labels are consistent with the saved-model fallback after a rescan. Source reviewed against local origin/main at 3c5ecbf336.

## Suspected code

- `MarkView/Resources/Editor/js/markview-architecture-bands.js` — `bandGroups()` declines the Code band layout when a standalone component is present at the root.
- `MarkView/Resources/Editor/js/markview-architecture-layout.js` — `layout()` sends the same graph to ELK when band placement declines it. Mixed Code graphs use a rightward layered default when no other direction is selected.
- `MarkView/Resources/Editor/js/markview-architecture-elements.js` — `boundedNodes()` can exclude root layers from the rendered overview when the Code view has more than 240 nodes and the rendered candidates exceed the viewport budget, subject to the current view and filter state.
- `MarkView/Models/Architecture/CodeArchitecture+View.swift` — `modelView()` copies saved layer labels into component roles. `placeContainers()` only creates a layer for a nonempty role, so a top-level component with an empty role can sit directly under the Code root.
- `MarkView/Models/Architecture/CodeArchitecture+Declarations.swift` — `displayModel()` prefixes component descriptions with “Previous analysis” when reusing a stale saved hierarchy and removes paths absent from the current inventory. This identifies the saved-model state to inspect during reproduction.

## Likely causes

- The checked code rejects the stacked layout when a Code root contains a standalone component. The resulting ELK fallback can lay out the same nodes horizontally, consistent with the screenshot.
- A saved top-level component with an empty layer role can reach the Code root without a layer container. Whether this occurred in the affected project remains unknown.
- When the Code overview exceeds its viewport budget, clipping can omit root nodes from the rendered diagram while retaining them in the underlying model. There is no affected payload to establish whether clipping occurred or whether the missing layers were already absent before rendering.

## Missing information

- The affected project's saved X-Ray analysis or full Code graph payload, paired with a prior root-overview screenshot or the names of the missing layers. This would let us identify the expected nodes and compare the source-backed hierarchy, the rendered root, and navigation to each layer's children.
- The affected MarkView build and project revision, plus the viewport size and active Code filters if the saved analysis reproduces the omission only in some overview states.

## Agreed

Agreed with the reporter in the discussion; where it differs from the sections above, this list applies.

- Restore the architectural layers that previously appeared in the X-Ray → Code root overview and are now missing.
- Display the restored layers in the stacked overview, with cross-cutting layers alongside the stack where present.
- Preserve navigation from each restored layer to its components and nested layers according to the source-backed hierarchy.

## Validity check

**Outcome:** Inconclusive (checked 2026-12-25). The status was not changed.

**Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance

**Reason:** The snapshot still skips the stacked layout when a saved analysis produces both layers and standalone components at the Code root. That fallback leaves the layer nodes intact. The Code overview can also omit root nodes when it reaches its display limit, but the affected project’s saved analysis and a prior overview or the names of the missing layers are needed to determine whether those specific layers are still absent and whether their components and nested layers remain reachable.

## Attachments

![assets/BUG-169-pasted-image-CCD87640-55EB-43F2-948F-BC23F4B682B2.png](assets/BUG-169-pasted-image-CCD87640-55EB-43F2-948F-BC23F4B682B2.png)

## Clarifications

**BQ-1** Что именно перестало отображаться в Code?
→ Пропали слои. В общем виде исчезли конкретные слои, которые раньше были видны.

## Discussion

### Boris Tsekinovsky · 2026-12-25

**BQ-1** Что именно перестало отображаться в Code?
→ Пропали слои. В общем виде исчезли конкретные слои, которые раньше были видны.

### AI · 2026-12-25

Понял: в корне X-Ray → Code исчезли конкретные слои, которые раньше были видны. В критерии приёмки зафиксируем их наличие в общем виде и доступ к их содержимому.

**Questions:**
- BQ-2 Можешь назвать хотя бы один исчезнувший слой и проект, где он раньше был виден, или прислать снимок прежнего общего вида?

## Original description

Код view совершенно не показывает больше полейеров.

## "Lifecycle blocker"

Resolved on 2026-12-26. BUG-169 was fixed in merged pull request 593 (commit 3159ed43) and released in v7.82.0; its GitHub issue #588 is closed as completed. The normal in-progress -> done transition was retried once after BUG-173 was merged (pull request 603, merge commit 0152ed6b) and released in v8.3.1, and the running MarkView (8.3.0, without that fix) still refused it because it reads the shared Validity check baseline "pull request #582" as a linked GitHub issue. On the supervisor's decision the status is written directly as done, with this reason; the Validity check section is unchanged.
