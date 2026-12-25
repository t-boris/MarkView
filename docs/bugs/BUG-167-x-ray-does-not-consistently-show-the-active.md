---
type: bug
id: BUG-167
title: X-Ray does not consistently show the active analysis stage
status: in-progress
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
questions:
  - id: BQ-1
    text: В каком проекте и в каком представлении X-Ray вы заметили задержку? Если X-Ray был открыт для отдельной папки, укажите её.
    why: Анализ всего проекта и анализ папки запускаются по-разному, а текущий этап виден только в некоторых представлениях.
    status: open
  - id: BQ-2
    text: Примерно сколько длилось ожидание, какая надпись была видна дольше всего и завершился ли расчёт?
    why: Это поможет определить, где искать задержку и на каком этапе пропадает полезная обратная связь.
    status: open
issue: "#586"
schema: 1
---

# X-Ray does not consistently show the active analysis stage

## Summary

X-Ray can spend a long time analyzing a project after the tab is opened, without consistently showing where the run is between source scanning, code architecture analysis, and functional mapping. Opening the workspace can start background analysis before the X-Ray tab opens, so opening the tab may reveal an existing run.

## Steps to reproduce

1. Open a source project with automatic X-Ray analysis enabled and an available assistant. Use a project whose saved analysis is missing or out of date to exercise the full pipeline.
2. Open the project-level X-Ray tab while analysis is running. Observe the first visible status and how it changes until results appear.
3. Switch between the Code overview and another X-Ray view during the run. Check whether each view identifies the current stage and which results are already available.

## Expected

While X-Ray analysis runs, show a persistent, high-level status in the tab across views. Identify the active stage and distinguish completed and pending work, including source scanning, code architecture analysis, and functional mapping when those stages run. Show counts where the total is known and keep available results usable while later stages continue.

## Actual

The reporter experiences a long wait after opening X-Ray and cannot tell which stage of code and functional analysis is underway. Source inspection confirms that X-Ray already shows some scanner and assistant activity, but that feedback does not cover the full run.

## Environment

MarkView for macOS. The affected app version, project, X-Ray scope, and selected view are unknown. The report is based on the user's observation and a read-only review of the current source and documentation. No live timing was captured.

## Suspected code

- `MarkView/Models/Architecture/ArchitectureStore+Scan.swift:26` — Clears one-step scanner progress before digest preparation, logical grouping, coverage calculation, and snapshot publication.
- `MarkView/Models/Architecture/ArchitectureStore+Automatic.swift:87` — Runs the automatic pipeline and publishes stage names through AutomaticState separately from structured toolbar progress.
- `MarkView/Resources/Editor/js/markview-architecture-toolbar.js:347` — The shared progress panel renders the structured progress payload and hides when that payload is empty.
- `MarkView/Resources/Editor/js/markview-architecture-traces.js:33` — Consumes the automatic stage names in the Code overview, which explains why those names are not consistently visible across X-Ray views.
- `MarkView/Models/Architecture/ArchitectureStore+CodeAnalysis.swift:40` — Reports code analysis as a single step covering evidence preparation, cache validation, and a potentially long assistant call with one possible repair.
- `MarkView/Models/Architecture/ArchitectureStore+Naming.swift:44` — Functional mapping may summarize source evidence in batches before making the final interpretation call.

## Likely causes

- The local scan clears detailed progress before preparing the source digest, loading feature evidence, building the logical view, and calculating coverage. During that interval, the updated snapshot is still pending and the interface can fall back to a generic scanning message.
- Automatic analysis tracks named stages separately from toolbar progress. The toolbar can show elapsed time, file counts, or assistant activity, while the stage name is shown only in the Code overview. As a result, the X-Ray tab has no consistent indication of completed, active, and pending stages.
- On a cache miss, code analysis can wait on an assistant response and may make one repair request after local validation. Functional mapping follows and can add batched assistant calls. These are plausible sources of latency. The slow stage in this report has not been measured.

## Missing information

- Affected project and X-Ray scope, including whether the delay occurs on a repeat open or after source changes.
- Approximate wait, visible status text, and whether the run eventually finishes.
- A timestamped trace of the affected run to distinguish local preparation, assistant work, and rendering latency.

## Original description

Когда мы открываем X-Ray, очень долго он начинает все считать. Я бы хотел бы на более высоком уровне, чтобы он показывал мне, где находится сейчас комплектация кода и функции. Потому что это абсолютно прогрессивный процесс.
