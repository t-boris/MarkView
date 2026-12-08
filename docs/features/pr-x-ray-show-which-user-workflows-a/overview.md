---
type: feature
id: pr-x-ray-show-which-user-workflows-a
title: "PR X-Ray: show which user workflows a change affects and what to test"
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-07
provenance: "Created by an AI agent through MarkView from MarkView product research, GitHub issue #495"
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: known
  Data Model: known
  Notifications: n/a
  Security: n/a
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
related: automatic-code-architecture
issues: [495]
understanding_notes:
  Problem: По списку изменённых компонентов ревьюеру трудно понять, какой шаг пользователя мог сломаться и как его проверить.
  Target Users: Функция предназначена для ревьюера, который изучает pull request и выбирает, что проверить.
  Primary Workflow: В PR X-Ray ревьюер видит затронутый процесс и конкретный шаг, может перейти к фрагменту diff и увидеть связанный QA-сценарий либо отметку о его отсутствии.
  Permissions: Для просмотра достаточно доступа на чтение к изменениям PR, сохранённым процессам и QA-сценариям проекта.
  Failure Scenarios: REQ-001 уже охватывает удаление и сдвиг строк, устаревшие ссылки на код, отсутствие QA-сценария и правку в том же файле за пределами диапазона шага.
  Data Model: Process Explorer хранит для шага путь и диапазон строк. QA-сценарии хранятся отдельно. В проверенных моделях явная связь между шагом и QA-сценарием не обнаружена.
  Notifications: Ревьюер получает результат при просмотре PR X-Ray.
  Security: Функция использует существующий доступ к коду проекта и diff. Отдельных требований безопасности в задаче не задано.
  Analytics: Критерии успеха проверяются на конкретном изменении кода. Сбор метрик использования в задачу не входит.
  Dependencies: Для сопоставления нужны diff PR и диапазоны строк сохранённых процессов. Чтобы показать конкретную QA-проверку, реализация должна уметь установить связь с её сценарием.
  Acceptance Criteria: Продуктовых вопросов не осталось. REQ-001 требует учитывать исходную и итоговую версии кода, различать прямое пересечение и предполагаемую зависимость, показывать основание в diff и состояние QA-связи. Приёмка предусмотрена на исторической регрессии или эквивалентном тестовом примере с посторонней правкой в том же файле. [REQ-001](/Users/boris/github.com/MarkView/docs/features/pr-x-ray-show-which-user-workflows-a/requirements/REQ-001.md:21)
questions_left: 0
---

# PR X-Ray: show which user workflows a change affects and what to test

## Idea

A reviewer can see which components a PR changes. Process Explorer separately stores user workflows with source ranges for individual steps. Connect the diff to those steps so a reviewer can answer “What could break for a user, and how can I check it?”

## Problem

## Scope
