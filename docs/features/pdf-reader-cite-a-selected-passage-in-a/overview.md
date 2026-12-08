---
type: feature
id: pdf-reader-cite-a-selected-passage-in-a
title: "PDF reader: cite a selected passage in a requirement or research note"
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-07
provenance: "Created by an AI agent through MarkView from MarkView product research, GitHub issue #497"
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: known
  Data Model: known
  Notifications: known
  Security: known
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
related: pdf-reading-in-markview
issues: [497]
understanding_notes:
  Problem: "При импорте PDF MarkView объединяет текст страниц. Для проверки обоснования требования нужна ссылка на конкретный фрагмент. [Код импорта](/Users/boris/github.com/MarkView/MarkView/Models/Lifecycle/FeatureIngest.swift:166) · [Issue #497](https://github.com/t-boris/MarkView/issues/497)"
  Target Users: Читатель, который добавляет обоснование к существующей записи или позже проверяет его по PDF.
  Primary Workflow: Выделить текст в PDF, добавить цитату в существующее требование или заметку, затем открыть её из Markdown и увидеть подсвеченный фрагмент. По терминологии проекта я трактую исследовательскую заметку как запись R внутри фичи. [Описание процесса](/Users/boris/github.com/MarkView/docs/architecture/modules/feature-workflow.md:5) · [REQ-001](/Users/boris/github.com/MarkView/docs/features/pdf-reader-cite-a-selected-passage-in-a/requirements/REQ-001.md:19)
  Permissions: Цитирование доступно для выделяемого текста и должно соблюдать разрешение PDF на копирование. Читалка уже проверяет это разрешение. [Проверка разрешения](/Users/boris/github.com/MarkView/MarkView/Models/Book/PDFReader.swift:115)
  Failure Scenarios: После правки PDF однозначное совпадение открывается на новом месте. Если фрагмент изменился, исчез или найден в нескольких местах, цитата помечается как требующая проверки. [REQ-001](/Users/boris/github.com/MarkView/docs/features/pdf-reader-cite-a-selected-passage-in-a/requirements/REQ-001.md:25)
  Data Model: "Черновик задаёт состав цитаты: ссылка на PDF относительно проекта, страница, выделенный текст и его окружение. Цитата сохраняется в Markdown. [REQ-001](/Users/boris/github.com/MarkView/docs/features/pdf-reader-cite-a-selected-passage-in-a/requirements/REQ-001.md:23)"
  Notifications: При открытии цитаты нужно сообщить, если фрагмент требует проверки. Отдельные уведомления не предусмотрены.
  Security: Цитата ссылается на PDF относительно проекта. Для читалки действует режим только для чтения. [DEC-004](/Users/boris/github.com/MarkView/docs/features/pdf-reading-in-markview/decisions/DEC-004.md)
  Analytics: Метрики и сбор событий в задаче не предусмотрены.
  Dependencies: Читалка уже поддерживает выделение текста, переход на страницу и подсветку результатов поиска. Требования и заметки фичи уже хранятся в Markdown. [Читалка PDF](/Users/boris/github.com/MarkView/MarkView/Models/Book/PDFReader.swift:194) · [Типы записей](/Users/boris/github.com/MarkView/MarkView/Models/Lifecycle/FeatureModels.swift:3)
  Acceptance Criteria: "Критерии уже заданы в REQ-001 и issue #497. Они включают повторное открытие после перезапуска, вставку страницы перед фрагментом и замену PDF с изменённой формулировкой. [REQ-001](/Users/boris/github.com/MarkView/docs/features/pdf-reader-cite-a-selected-passage-in-a/requirements/REQ-001.md:21) · [Issue #497](https://github.com/t-boris/MarkView/issues/497)"
questions_left: 0
---

# PDF reader: cite a selected passage in a requirement or research note

## Idea

A feature can ingest a PDF as a source, but ingestion joins page text. A reader reviewing a requirement later needs a direct route back to the passage that supports it. Add actions to cite a selection in an existing requirement or research note.

## Problem

## Scope
