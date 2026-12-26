---
type: bug
id: BUG-165
title: X-Ray toolbar button lacks a persistent open-tab highlight
status: done
severity: low
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
questions:
  - id: BQ-1
    text: В какой момент верхняя кнопка X-Ray остаётся без цветового выделения?
    why: В коде уже видно, почему пропадает индикатор фоновой вкладки. Если кнопка не выделяется даже при активном X-Ray, нужно дополнительно проверить синхронизацию состояния окна.
    options:
      - label: Сразу после открытия
        text: X-Ray уже отображается на экране, но верхняя кнопка не меняет цвет.
      - label: После переключения
        text: Пока X-Ray активен, кнопка выделена. После перехода на другую вкладку выделение полностью пропадает.
      - label: В обоих случаях
        text: Кнопка не выделяется ни при активной, ни при фоновой вкладке X-Ray.
    status: answered
    answer: В обоих случаях. Кнопка не выделяется ни при активной, ни при фоновой вкладке X-Ray.
issue: "#584"
schema: 1
ready_to_fix: true
issues: []
updated: 2026-12-26
---

# X-Ray toolbar button lacks a persistent open-tab highlight

## Summary

The top toolbar X-Ray button lacks a background open-tab indicator. The reporter also saw the active highlight missing. The agreed fix covers both states for project-wide and scoped X-Ray tabs, including clearing the mark after the last tab closes. The New Prototype and Issues toolbar proposals remain separate and undecided.

## Steps to reproduce

1. Open a MarkView project folder with a Markdown document.
2. Click X-Ray in the top toolbar or press ⌘4. With the project-wide X-Ray visible, check the button's active highlight.
3. Select the Markdown document while leaving X-Ray open. Check for the blue icon and dot used by background tool tabs.
4. Reselect X-Ray, then close its tab. Check that the active highlight returns on reselection and clears when the last X-Ray closes. Exercise the case where a document takes over at the same tab index.
5. Repeat with a folder-scoped X-Ray. With both project-wide and scoped X-Ray tabs open, close one and select the document. Check that the background mark persists until the remaining X-Ray tab closes.

## Expected

The top toolbar button uses the standard active highlight whenever a project-wide or scoped X-Ray tab is displayed. If another view is displayed and at least one X-Ray tab remains open, the button shows the standard blue icon and dot. Closing the last X-Ray tab clears both marks.

## Actual

The reporter confirmed in BQ-1 that the button showed no highlight while X-Ray was visible or while it remained open in the background. Source inspection confirms the missing background indicator. The normal X-Ray opening path sets the project-map area, which should trigger the active highlight through the shared toolbar renderer. The reported failure while X-Ray is visible remains unverified in the running app. Source inspection also identifies a possible stale highlight when the last X-Ray tab closes and a document takes over at the same tab index.

## Environment

Native macOS MarkView project window, top toolbar. Static inspection against the local origin/main ref at 3c5ecbf336 (2026-12-25). The reporter's app build, macOS version and theme are unknown. No live UI check was performed.

## Suspected code

- `MarkView/Views/Workspace/WorkspaceWindow+Header.swift` — The X-Ray button uses only the project-map selection flag. The shared renderer supports the blue background dot, and registered tool buttons derive their marks from open tabs and current visibility.
- `MarkView/Views/Workspace/WorkspaceWindow+Events.swift` — The index-change handler maps architecture and Insight tabs to the project-map area and documents to the files area. It can miss a change in tab identity at the same index.
- `MarkView/Models/Workspace/TabsController.swift` — Tab removal normalizes the active index. A successor can occupy the same numeric index as the closed tab.
- `MarkView/Models/Workspace/WorkspaceManager+Hosts.swift` — showXRayTab sets the project-map area before opening or reselecting the tab. This is the state transition to verify during a live reproduction of the active-state symptom.

## Likely causes

- The X-Ray button passes only the project-map area flag to the shared renderer. The background open flag defaults to false, so switching to a document clears the highlight even when X-Ray remains open.
- The active highlight depends on the workspace area alone. It does not check the identity of the displayed tab or whether the center panel is visible.
- Workspace-area synchronization watches the numeric active tab index. Closing a tab can change the active tab's identity at the same index and leave the previous workspace area in place. This explains the possible stale highlight on close. The cause of the reported missing highlight while X-Ray is visible remains undetermined.

## Missing information

- The reported active-state failure still needs a live reproduction. The app build, theme and exact route to the visible X-Ray tab would help distinguish a rendering issue from a workspace-state issue if the ordinary opening path shows the active highlight.

## Agreed

Agreed with the reporter in the discussion; where it differs from the sections above, this list applies.

- Fix the top toolbar X-Ray button for both active and background tabs.
- Use the standard active highlight whenever a project-wide or scoped X-Ray tab is displayed.
- Use the standard blue open-tab indicator when at least one X-Ray tab remains open in the background. Clear the indicator when the last X-Ray tab closes.
- The New Prototype and Issues toolbar proposals remain separate and undecided.

## Validity check

**Outcome:** Still present on main (checked 2026-12-25).

**Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance

**Reason:** WorkspaceWindow+Header.swift still derives X-Ray highlighting solely from the project-map area and leaves the background open flag false. Opening or reselecting a project-wide or scoped X-Ray tab sets the project-map area and enables the active highlight in code. Switching to a document sets the files area and clears the highlight while X-Ray remains open, so the blue background indicator never appears. Closing the last X-Ray tab can also leave the active highlight stale: if a document takes over at the same tab index, the index-change handler does not update the workspace area.

## Clarifications

**BQ-1** В какой момент верхняя кнопка X-Ray остаётся без цветового выделения?
→ В обоих случаях. Кнопка не выделяется ни при активной, ни при фоновой вкладке X-Ray.

## Discussion

### Boris Tsekinovsky · 2026-12-25

**BQ-1** В какой момент верхняя кнопка X-Ray остаётся без цветового выделения?
→ В обоих случаях. Кнопка не выделяется ни при активной, ни при фоновой вкладке X-Ray.

### AI · 2026-12-25

Принято: подсветку нужно исправить в обоих состояниях. После вашего подтверждения баг можно передать в разработку.

## Original description

Подумаем, может быть, создание нового прототипа нам не нужно в этом кнопках. Может быть, мы как-то View перенесем в этот Proceed кнопки, в этом роде. Сейчас пока непонятно, что делать. И второе, X-Ray не выделяется, если открыть темп. Он у нас не выделяется цветом почему-то. И кстати, IshUse, я тоже думаю, надо убрать от верхних кнопок. Вообще, наверное, отсюда не догнать.

## "Lifecycle blocker"

Resolved on 2026-12-26. BUG-165 was fixed in merged pull request 593 (commit 3159ed43) and released in v7.82.0; its GitHub issue #584 is closed as completed. The normal in-progress -> done transition was retried once after BUG-173 was merged (pull request 603, merge commit 0152ed6b) and released in v8.3.1, and the running MarkView (8.3.0, without that fix) still refused it because it reads the shared Validity check baseline "pull request #582" as a linked GitHub issue. On the supervisor's decision the status is written directly as done, with this reason; the Validity check section is unchanged.
