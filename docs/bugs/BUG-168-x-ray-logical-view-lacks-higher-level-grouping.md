---
type: bug
id: BUG-168
title: X-Ray Logical view lacks higher-level grouping and fails to drill down
status: done
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
questions:
  - id: BQ-1
    text: В каком проекте это произошло и как назывался кубик, по которому вы дважды щёлкнули?
    why: По проекту и названию можно найти конкретный узел и проверить, были ли у него дочерние элементы.
    status: open
  - id: BQ-2
    text: В каком состоянии был Analyze, когда это произошло?
    why: До завершения анализа и после него логические группы могут строиться из разных данных.
    options:
      - label: Анализ завершился
        text: Я запустил Analyze и дождался завершения.
      - label: Анализ шёл
        text: Я щёлкнул, пока Analyze ещё выполнялся.
      - label: Анализ не запускал
        text: Я открыл представление и не нажимал Analyze.
      - label: Не помню
        text: Не помню, запускался ли Analyze.
    status: answered
    answer: Не помню. Не помню, запускался ли Analyze.
  - id: BQ-3
    text: В каком проекте это произошло и как назывался блок, по которому вы дважды щёлкнули? Если помните только что-то одно, укажите это.
    why: Проект или название блока поможет найти нужный участок графа и понять, какое содержимое должно открываться.
    status: open
issue: "#587"
schema: 1
issues: []
updated: 2026-12-26
---

# X-Ray Logical view lacks higher-level grouping and fails to drill down

## Summary

X-Ray Logical can show a shallow hierarchy, and the reporter could not open the box they double-clicked. The source explains how single-child groups are formed and how a functional leaf can ignore double-click. The clicked node is still unknown, so the navigation symptom remains unconfirmed for groups that have children.

## Steps to reproduce

1. Open a project with indexed source and no saved interpretation. Use a project where one subject has a single observed operation.
2. Open X-Ray → Logical. Inspect the top level and record whether capabilities with evidence of a shared purpose appear under a common group.
3. Double-click the outer subject group and check whether the graph shows its child. Then double-click the inner operation if it has implementation links and no logical children. Record the results separately.
4. Run Analyze to completion and repeat with the saved interpretation. Compare a group with indexed children and a capability with linked implementations only.

## Expected

Logical groups related capabilities at a higher level when source or explicit build or deployment evidence supports the grouping. Each grouping is traceable to that evidence, and unsupported relationships remain unresolved. Double-clicking a group opens its next logical level and displays its contents.

## Actual

The reporter saw a box containing a single box at the first visible level and found no meaningful grouping above it. Double-clicking the reported box did not open a deeper view. Source review confirms a no-op path for functional leaves with implementation links. The reported interaction has yet to be reproduced in the running app.

## Environment

MarkView for macOS. Reviewed the checked-out source and confirmed the relevant files match the local origin/main ref at 3c5ecbf336. The project declares version 7.81.0. The installed version is unknown, and the reporter does not remember whether Analyze ran.

## Suspected code

- `MarkView/Models/Architecture/ArchitectureStore+Payload.swift:126` — Adds the functional projection when a source index is available. The presence of that projection affects both view selection and double-click routing.
- `MarkView/Models/Architecture/FunctionalArchitecture.swift:39` — Uses saved parent and layer values for analyzed capabilities, groups provisional operations by subject, and stores implementation declarations as cross-links.
- `MarkView/Resources/Editor/js/markview-architecture-views.js:177` — Indexes logical children from parent relationships. Linked Code implementations do not contribute to that index.
- `MarkView/Resources/Editor/js/markview-architecture-graph.js:164` — Requires indexed children to drill into a layer or component in the functional projection. A functional leaf falls through to activate and openLeaf, which provide no action for a leaf of that kind.

## Likely causes

- Before Analyze, the functional projection groups observed actions by subject. A subject with one operation produces a group with one child, and resolved calls add interaction edges without affecting the hierarchy.
- With a saved interpretation, the projection uses the supplied parent and layer values. Sparse nesting in those values can leave the analyzed view shallow as well.
- A functional component can have linked implementations and zero indexed children. Double-click then falls through to a leaf handler with no action for that component kind. If the reporter clicked a group with indexed children, this path does not explain the failure because that group is eligible for drill-down.

## Missing information

- The affected project and clicked node label or a screenshot identifying the node. This would distinguish the outer group from its inner component and establish whether the clicked node had logical children.
- The installed MarkView version and whether a saved interpretation was active during the incident. Reproduction can cover both analysis states without relying on the reporter's recollection.

## Agreed

Agreed with the reporter in the discussion; where it differs from the sections above, this list applies.

- The Logical view shows meaningful higher-level groups of related capabilities when supported by semantic evidence.
- Double-clicking a group opens its next logical level and displays its contents.

## Validity check

**Outcome:** Still present on main (checked 2026-12-25).

**Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance

**Reason:** Logical can still show a subject group containing a single action. FunctionalArchitecture.swift groups provisional actions by subject and uses saved parent and layer values when Analyze has produced an interpretation. The graph drills into groups with indexed children, but implementation links are indexed separately. Double-clicking a functional capability with implementation links and no logical children reaches a leaf handler that takes no action. The snapshot still permits both symptoms. The reporter’s exact project and clicked node remain unverified.

## Clarifications

**BQ-2** В каком состоянии был Analyze, когда это произошло?
→ Не помню. Не помню, запускался ли Analyze.

## Discussion

### Boris Tsekinovsky · 2026-12-25

**BQ-2** В каком состоянии был Analyze, когда это произошло?
→ Не помню. Не помню, запускался ли Analyze.

### AI · 2026-12-25

Состояние Analyze остаётся неизвестным. При воспроизведении проверим оба случая — до запуска Analyze и после его завершения.

**Questions:**
- BQ-3 В каком проекте это произошло и как назывался блок, по которому вы дважды щёлкнули? Если помните только что-то одно, укажите это.

## Original description

Логическая репрезентация у меня, я не могу зайти внутрь, то есть он показывает первый уровень, причем кубика, в нем один кубик только. То есть он не виден и никаких объединений получается не делает. То есть мне нужно было, чтобы на более высоком уровне было объединение. И плюс к этому, когда мы заходим внутрь, он должен заходить внутрь. Когда я DoubleClick нажимаю, должен заходить внутрь, а он вообще не заходит.

## "Lifecycle blocker"

Resolved on 2026-12-26. BUG-168 was fixed in merged pull request 593 (commit 3159ed43) and released in v7.82.0; its GitHub issue #587 is closed as completed. The normal in-progress -> done transition was retried once after BUG-173 was merged (pull request 603, merge commit 0152ed6b) and released in v8.3.1, and the running MarkView (8.3.0, without that fix) still refused it because it reads the shared Validity check baseline "pull request #582" as a linked GitHub issue. On the supervisor's decision the status is written directly as done, with this reason; the Validity check section is unchanged.
