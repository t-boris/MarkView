---
type: feature
id: qa-turn-a-web-finding-into-a-repeatable
title: "QA: turn a web finding into a repeatable Playwright regression test"
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-07
provenance: "Created by an AI agent through MarkView from MarkView product research, GitHub issue #496"
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: known
  Data Model: known
  Notifications: n/a
  Security: known
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
related: end-to-end-qa
issues: [496]
understanding_notes:
  Problem: При повторной проверке ассистент заново выбирает действия браузера. Цель — воспроизвести ту же проверку после исправления. Объём уже определён в [задаче №496](https://github.com/t-boris/MarkView/issues/496) и [REQ-001](/Users/boris/github.com/MarkView/docs/features/qa-turn-a-web-finding-into-a-repeatable/requirements/REQ-001.md).
  Target Users: Разработчик сохраняет тест и запускает его локально. Тот же тест может выполнить CI.
  Primary Workflow: Разработчик выбирает «Save as regression test» у веб-находки. MarkView формирует читаемый тест Playwright по относящимся к ней действиям и даёт проверить ожидаемый результат. В область функции входит сценарий с одним пользователем и одним браузером.
  Permissions: Исходный запрос не вводит отдельных ролей или разрешений для экспорта.
  Failure Scenarios: REQ-001 требует использовать устойчивые локаторы и показывать разработчику действия, для которых найдено несколько подходящих элементов.
  Data Model: Сейчас находка хранит описание проблемы и предлагаемое улучшение, а журнал — текстовые записи действий. Для экспорта нужны воспроизводимые действия, явный ожидаемый результат и ссылка на находку или баг. [Модель находки](/Users/boris/github.com/MarkView/MarkView/Models/QA/QAEffort.swift:46) · [Журнал прогона](/Users/boris/github.com/MarkView/MarkView/Models/QA/QARun.swift:175)
  Notifications: Отдельные уведомления в сценарии экспорта не предусмотрены.
  Security: Сгенерированный файл должен исключать учётные данные и секреты записанной сессии.
  Analytics: Для приёмки достаточно проверить поведение теста. Продуктовые метрики в задаче не заданы.
  Dependencies: Тест выполняется через Playwright без модели и открытой сессии MarkView. Экспорт сопровождается инструкциями для локального запуска и CI.
  Acceptance Criteria: На версии с дефектом тест должен дойти до проверки ожидаемого результата и упасть именно на ней. На исправленной версии тот же тест должен пройти. Эти условия уже записаны в REQ-001.
questions_left: 0
---

# QA: turn a web finding into a repeatable Playwright regression test

## Idea

A web QA run can capture a failure and file a bug. Rechecking it currently asks an assistant to choose browser actions again. Add “Save as regression test” to a finding so the developer and CI can run the same check after a fix.

## Problem

## Scope
