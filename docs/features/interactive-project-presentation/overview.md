---
type: feature
id: interactive-project-presentation
title: Interactive Project Presentation
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-24
provenance: Created from the feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: partial
  Data Model: known
  Notifications: n/a
  Security: partial
  Analytics: n/a
  Dependencies: partial
  Acceptance Criteria: known
schema: 1
ui_change: yes
understanding_notes:
  Problem: Новому участнику нужен связный обзор и возможность разобраться в отдельной теме, а затем продолжить с исходного слайда.
  Target Users: Борис выбрал нового участника команды. Первые слайды объясняют назначение проекта и показывают один пользовательский сценарий от цели до результата.
  Primary Workflow: Читатель листает обзор, открывает упомянутую тему, углубляется дальше и возвращается к исходному слайду. Сохранённые ветви можно снова открыть в MarkView.
  Permissions: Для сценария нужны чтение кода, документации и медиа выбранного проекта и запись презентации в этот проект.
  Failure Scenarios: Сбои генерации медиа и записи презентации остаются случаями для проверки при реализации.
  Data Model: Обзор и тематические презентации состоят из упорядоченных слайдов. Каждая ветвь связана с конкретным родительским слайдом. Эти связи сохраняются между просмотрами.
  Notifications: В описанном сценарии уведомления не требуются.
  Security: Руководство MarkView требует проверять пути к файлам и не записывать в журнал ключи и полное содержимое документов. Обработка данных при создании медиа зависит от реализации.
  Analytics: Для проверки сценария достаточно наблюдаемого поведения презентации.
  Dependencies: В Recursive Insight уже есть открытие и повторное использование дочерних тем. Возможность создавать иллюстрации, видео и анимацию согласована для презентаций; средство генерации ещё не определено.
  Acceptance Criteria: Можно проверить вступительный сценарий, показ и создание медиа, вложенный переход с возвратом на тот же слайд и повторное открытие сохранённого дерева без генерации.
questions_left: 0
issue: "#570"
priority: high
---

# Interactive Project Presentation

## Idea

Generate a project tour from its code and documentation. The reader can follow the overview in order or open a presentation about a topic mentioned on any slide. Proposed layout: one slide in the center, a topic path above it, and the position within the current deck below it. For example, a reader on “Project overview · 3 of 7” could open “Search,” explore “Indexing” inside it, then return to slide 3 and continue the overview.

## Problem

A short project introduction needs to tell a coherent story, but each reader needs detail in different places. A reader should be able to investigate a question when it arises and resume the introduction without losing their place.

## Scope

In scope: one project, an overview for a new team member grounded in code and documentation and opening with the project's purpose and one end-to-end user scenario, multimedia slides that use existing project media (including existing video files) or visuals created for the slide — diagrams and scripted animations generated as HTML/SVG/CSS and rendered in the web view, and static illustrations created through an external generative model; no video files are generated, topic presentations generated on demand, navigation back through the tree, and saving the overview and explored topic decks in the project for reopening in MarkView. The result is not shared: a project can have several named presentations, each with its own tree; the presentation trees are stored in the project folder in a location excluded from version control, each team member has their own presentations on their own machine, and sharing them is out of scope for the first version. Proposed exclusions for the first version: manual slide authoring and collaborative editing.

## Existing behaviour

- Architecture Scanner already connects documentation to code. It resolves document links and path mentions to source files or folders. (`MarkView/Models/Architecture/ArchitectureScanner+Documents.swift`)
- Recursive Insight already starts an interactive overview from a Markdown document or a folder containing Markdown. Its output is organized into sections. (`MarkView/Models/Insight/InsightCoordinator.swift`)
- Insight opens a suggested or custom topic as a child page on demand and can reuse an existing child. This provides a navigation precedent for topic decks. (`MarkView/Models/Insight/InsightSession+DeepDive.swift`)
- In an Insight page, selecting text gives the reader a way to explore a topic beyond the suggested choices. (`MarkView/Resources/Editor/js/markview-insight-srcdoc.js`)
- The existing slideshow advances through images in a folder. Each item corresponds to an image file. (`MarkView/Views/Workspace/ImageViewerView.swift`)

## Preview

[Open the HTML preview](preview/index.html)
