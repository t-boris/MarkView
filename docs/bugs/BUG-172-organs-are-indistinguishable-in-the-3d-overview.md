---
type: bug
id: BUG-172
title: Organs are indistinguishable in the 3D overview
status: done
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
questions:
  - id: BQ-1
    text: Какой проект был открыт на снимке? Если помните, укажите путь к проекту и выбранную ревизию или снимок.
    why: Состав органов зависит от анализируемого исходного кода. Подсказка BrokerFabric помогает найти элемент карты, но не определяет исходный снимок.
    status: open
  - id: BQ-2
    text: Если открывали Outline клавишей O, как органы выглядели в списке?
    why: Список поможет отличить ошибку определения состава органов от проблемы размещения и отображения.
    options:
      - label: Несколько понятных органов
        text: В списке видны отдельные органы с понятными названиями, а на карте они сливаются.
      - label: Одна большая группа
        text: В списке тоже всё собрано в одну или несколько слишком общих групп.
      - label: Не проверял
        text: Проблему заметил только на 3D-карте.
    status: answered
    answer: "Одна большая группа. В списке тоже всё собрано в одну или несколько слишком общих групп.\nAttachments: BUG-172-87BA0FBB-pasted-image-64B8A864-A158-4214-927C-B2A515722C2C.png"
  - id: BQ-3
    text: BQ-1. Какой проект был открыт на снимке? Достаточно названия или пути. Если известна ревизия или сохранился снимок исходников, добавьте их.
    why: Это позволит разработчику воспроизвести именно эту группировку и проверить, какие границы органов подтверждаются исходниками.
    status: open
issue: "#591"
schema: 1
issues: []
updated: 2026-12-26
---

# Organs are indistinguishable in the 3D overview

## Summary

The shared Organism model drops evidence-backed file membership when a directory module contains files with different or unresolved owners. The reporter also saw broad groups in Outline and overlapping bodies in the 3D overview, which made the architecture difficult to read.

## Steps to reproduce

1. Use the three Swift files from `OrganismSystemsOrganTests.testLinkedDeclarationsFormAnOrganAcrossDirectories` as a live workspace. Keep `OrderStore` in `different/Two.swift` and the unrelated `BillingService` in `different/Three.swift`.
2. Build the Organism model and compare the `Order` source proposal with the resolved organ membership. Check whether `different/Two.swift` remains in Order and `different/Three.swift` remains unresolved.
3. Open the same workspace in X-Ray → Organism. Press O to open Outline and compare the file memberships with the model.
4. On a workspace containing multiple evidence-backed organs, inspect the default 3D overview. Check each organ's silhouette and label, select its body and label, and compare the resulting card with the one opened from Outline. Rotate the view to check whether overlap depends on the camera angle.

## Expected

Outline and the 3D overview show the same organ membership, derived from source semantics and explicit build or deployment declarations. Each supported file retains its membership when neighboring files have another owner or unresolved ownership. Unresolved code remains identifiable. At the default overview scale, each evidence-backed organ has a distinct, legible silhouette and can be identified and selected independently. Selecting an organ by its body, label, or Outline entry opens the same card with its responsibility, membership, and supporting evidence.

## Actual

The reporter saw one or a few overly broad groups in Outline. Both attachments are identical and show the 3D overview, where a dominant blue body shares screen space with smaller meshes and colored rings. The visible tooltip reads “BrokerFabric — Stopped.” On the reviewed revision, tracing the Order fixture through the grouping code shows that `different/Two.swift` loses its Order membership when its directory module also contains unresolved `different/Three.swift`. The original scene was not replayed.

## Environment

MarkView for macOS, X-Ray → Organism, full 3D overview and Outline. Source review used the local `origin/main` ref at `3c5ecbf336` on 2026-12-25. The installed version used for the screenshot is unknown.

## Suspected code

- `Packages/MarkViewCore/Sources/MarkViewCore/OrganismOrganGrouping.swift` — `group` reduces file-level evidence to unanimous module ownership and combines unowned modules under Unassigned code. `measure` computes a sphere that encloses all member placements.
- `Packages/MarkViewCore/Tests/MarkViewCoreTests/OrganismSystemsOrganTests.swift` — The Order fixture verifies source proposal membership. It stops before checking whether the resolved group preserves that membership.
- `Packages/MarkViewCore/Sources/MarkViewCore/OrganismOrganPlacement.swift` — Organ and module placement affect whether separate groups overlap in the overview projection.
- `Packages/MarkViewCore/Sources/MarkViewCore/OrganismAnatomyLayout.swift` — Overview framing uses the overall body envelope, which can make smaller groups difficult to distinguish at the initial scale.
- `MarkView/Resources/Editor/js/markview-organism-scene-shells.js` — Shell visibility, opacity, and depth writing determine whether a large shell obscures neighboring bodies.
- `MarkView/Resources/Editor/js/markview-organism-scene-label-overview.js` — Overview label placement considers larger regions first, which can leave smaller organs without visible labels.

## Likely causes

- Confirmed by source inspection. The source index records membership per file, but the shared Organism grouping assigns ownership per module. Every non-configuration file in a module must agree on a single nonempty owner. Mixed or missing ownership can therefore send supported members into the same Unassigned code group as unresolved members.
- Possible visual contributor. The enclosing shell and ring of a broad group can overlap smaller organs in the default camera projection. Opaque shells can occlude smaller bodies, and size-prioritized label placement can leave smaller organs unlabeled. Their contribution to the reported scene remains unverified.

## Missing information

- The original workspace root and source revision or snapshot are needed to replay the BrokerFabric scene and establish which groups were present.
- The original MarkView version, view settings, camera state, and full Outline membership are needed to isolate any additional 3D presentation defect. The Order fixture is sufficient to start fixing the shared grouping defect.

## Agreed

Agreed with the reporter in the discussion; where it differs from the sections above, this list applies.

- Address overly broad organ grouping in the shared Organism model so that both Outline and the 3D overview reflect the same evidence-backed boundaries.
- Derive organ boundaries and membership from source semantics and explicit build or deployment declarations. Keep unsupported ownership identifiable as unresolved.
- At overview scale, each evidence-backed organ has a legible silhouette and can be identified and selected independently.
- Selecting an organ opens its card with its responsibility, membership, and supporting evidence.

## Validity check

**Outcome:** Still present on main (checked 2026-12-25).

**Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance

**Reason:** The shared Organism model still discards evidence-backed membership when files in the same directory have different or missing owners. The existing Order fixture shows the gap: the source index recognizes different/Two.swift as part of Order, but OrganismOrganGrouping sends the entire directory module to Unassigned code because a neighboring file has no owner. Outline lists that shared grouping, and the 3D overview can draw Unassigned code as one opaque shell and ring enclosing its dispersed modules. This leaves a path for the broad grouping to obscure other organs and prevent independent selection from some angles. The original BrokerFabric screenshot and camera state were not reproduced.

## Attachments

![assets/BUG-172-pasted-image-6063989A-CE30-4929-B117-D9D35C0AB22C.png](assets/BUG-172-pasted-image-6063989A-CE30-4929-B117-D9D35C0AB22C.png)
- [BUG-172-87BA0FBB-pasted-image-64B8A864-A158-4214-927C-B2A515722C2C.png](assets/BUG-172-87BA0FBB-pasted-image-64B8A864-A158-4214-927C-B2A515722C2C.png)

## Clarifications

**BQ-2** Если открывали Outline клавишей O, как органы выглядели в списке?
→ Одна большая группа. В списке тоже всё собрано в одну или несколько слишком общих групп.
Attachments: BUG-172-87BA0FBB-pasted-image-64B8A864-A158-4214-927C-B2A515722C2C.png

## Discussion

### Boris Tsekinovsky · 2026-12-25

**BQ-2** Если открывали Outline клавишей O, как органы выглядели в списке?
→ Одна большая группа. В списке тоже всё собрано в одну или несколько слишком общих групп.
Attachments: BUG-172-87BA0FBB-pasted-image-64B8A864-A158-4214-927C-B2A515722C2C.png

### AI · 2026-12-25

По вашему уточнению, слишком общая группировка видна и в Outline. Поэтому в объём исправления входит проверка состава органов по исходникам. После этого нужно проверить, что выделенные органы различимы и доступны для выбора на 3D-карте. Причину объединения пока не установили.

**Questions:**
- BQ-3 BQ-1. Какой проект был открыт на снимке? Достаточно названия или пути. Если известна ревизия или сохранился снимок исходников, добавьте их.

## Original description

Очень плохо сделан организм, нет нормальных органов, все выглядит в одну кучу, все вставлено в одну кучу, нельзя понять, что это такое.

## "Lifecycle blocker"

Resolved on 2026-12-26. BUG-172 was fixed in merged pull request 593 (commit 3159ed43) and released in v7.82.0; its GitHub issue #591 is closed as completed. The normal in-progress -> done transition was retried once after BUG-173 was merged (pull request 603, merge commit 0152ed6b) and released in v8.3.1, and the running MarkView (8.3.0, without that fix) still refused it because it reads the shared Validity check baseline "pull request #582" as a linked GitHub issue. On the supervisor's decision the status is written directly as done, with this reason; the Validity check section is unchanged.
