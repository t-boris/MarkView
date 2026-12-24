---
type: feature
id: development-work-in-progress-view-in-x-ray
title: Development (Work-in-Progress) view in X-Ray and Organism
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-24
provenance: Created from the feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: partial
  Data Model: partial
  Notifications: known
  Security: n/a
  Analytics: n/a
  Dependencies: partial
  Acceptance Criteria: partial
schema: 1
ui_change: yes
understanding_notes:
  Problem: Во время работы AI-агента не видно, где в архитектуре идут изменения; существующие сравнения запускаются вручную и не обновляются сами.
  Target Users: Разработчик, который дал AI-агенту большую задачу и наблюдает за ходом работы.
  Primary Workflow: Один переключатель на проект, сессия живёт, пока открыт проект, подсветка и значки, переход внутрь до уровня функций, «начать заново».
  Permissions: Режим только для чтения, локальное приложение — прав доступа нет.
  Failure Scenarios: Не описаны крайние случаи (очень много изменённых файлов, удалённые элементы, файлы вне схемы) — их покроет ревью спецификации, спрашивать не нужно.
  Data Model: Известны точка отсчёта сессии, статусы «добавлено / изменено / удалено», изменение размера и сложности; внутреннее устройство выберет исполнитель.
  Notifications: Анимированный значок, пока файл менялся в последние 60 секунд, затем статичный значок «изменено»; других уведомлений нет.
  Security: Только чтение локальных файлов открытого проекта, данные никуда не передаются.
  Analytics: Сбор метрик не запрашивался.
  Dependencies: В проекте уже есть отслеживание изменений на диске, сравнение Организма и расчёт сложности; как именно их использовать — решение исполнителя.
  Acceptance Criteria: Критерии для переключателя уточнены; у остальных требований они есть в черновом виде и будут проверены на ревью.
questions_left: 0
issue: "#572"
---

# Development (Work-in-Progress) view in X-Ray and Organism

## Idea

A switchable "Development / Work in progress" view for every X-Ray view, including the Organism. When it is on, only the parts of the project that currently differ from the Development session baseline (taken when the view was switched on, or when the user last chose "start over") are highlighted and carry a work-in-progress badge (animated while changes are happening); everything else is dimmed, including a part that has become identical to the baseline again. The user can drill into a highlighted part to see which components are affected, whether each was added or modified, what changed inside it and how its size/complexity moved. The main use case: after handing a large task to an AI agent, watch at a high level where in the project it is making changes.

## Problem

When an AI agent works on a large task, the user cannot see where in the architecture it is changing things while it works. The existing tools answer a different question: the PR X-Ray and the Organism revision comparison show a change set on demand, after the user chooses a comparison, and do not update or signal activity while the work is going on. There is no single, always-available overlay across the X-Ray views that says "this is being changed right now" and lets the user drill in.

## Scope

In: a Development-view toggle available in all X-Ray views and the Organism; highlighting of changed elements with a WIP badge and an activity indicator; dimming of everything unchanged; an idle state when nothing currently differs from the session baseline; drill-down from a highlighted element to its changed components with added/modified/removed status, what changed, and size/complexity change; channel, external-exchange and security changes since the session baseline in the drill-down; live update while changes arrive.

Out: editing, reverting or approving changes from this view; AI review or explanation of the changes (the PR X-Ray already does this); controlling or stopping the AI agent; changes on GitHub pull requests or remote branches; history/replay of past development sessions.

## Existing behaviour

- The Organism can already compare a base commit with the local working tree ("Live Local") and returns an architectural diff. It runs on demand via the organismCompareRevisions command, not continuously. (`MarkView/Models/Architecture/OrganismRevisionComparison.swift`)
- The Organism diff model already classifies modules, files, functions, channels and external exchanges as added / removed / modified / unchanged, with LOC before/after/delta per module, file and function, plus a security diff. It carries no complexity delta. (`Packages/MarkViewCore/Sources/MarkViewCore/OrganismRevisionDiff.swift`)
- The PR X-Ray has a "local" source: this checkout against its base branch (commits + uncommitted + untracked files, up to 200 new text files of at most 512 KB), plus comparisons with a chosen ref or historical commit. Read-only, nothing is checked out. (`MarkView/Models/Architecture/ChangeSource.swift`)
- An X-Ray tab has a scope: whole project, one folder, or the pull request's change ("#pr"). There is no development / work-in-progress scope or mode. (`MarkView/Models/Architecture/XRayScope.swift`)
- ProjectChangeScanner tracks disk changes (added / modified / deleted, with before and current text) from the moment the project opens, against an in-memory baseline that the user can acknowledge. It explicitly does not claim which process made a change, and it excludes the agents' git worktrees (.claude/worktrees) and docs/handoffs. (`MarkView/Models/Architecture/ProjectChangeReview.swift`)
- An FSEvents watcher on the project root already reports changes to the automatic code analysis, coalesced over 3 seconds, ignoring .dde, .git, build output and dependency folders. (`MarkView/Models/Architecture/ProjectChangeWatcher.swift`)
- The scanner already computes per-function cyclomatic complexity for a file (count, maximum, functions over 10, decision points). (`MarkView/Models/Architecture/ArchitectureScanner+Complexity.swift`)
- The X-Ray already has a pattern for live, in-progress highlighting: places from an AI answer still being written are shown on the diagram as they arrive (about 0.7 s batching) and saved only when the answer is complete. (`MarkView/Models/Architecture/XRayFilterStore+Live.swift`)
- Cockpit managed agent runs may work in a separate git worktree; the app can already list worktrees and resolve the checkout a run actually works in. (`MarkView/Models/Cockpit/CockpitDeliveryProbe.swift`)
- All actions an X-Ray page may request are listed in one command enum (PR X-Ray, Organism build/compare/capture-local, open file on its change, per-file PR diff). There is no command for a development view. (`MarkView/Models/Architecture/XRayCommand.swift`)

## Preview

[Open the HTML preview](preview/index.html)
