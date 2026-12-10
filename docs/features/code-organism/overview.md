---
type: feature
id: code-organism
title: Code Organism
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-10
provenance: Created from the feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: known
  Data Model: known
  Notifications: n/a
  Security: known
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
understanding_notes:
  Problem: Разработчику нужна узнаваемая карта репозитория, которая сохраняет геометрию между сессиями и коммитами и показывает записанные прогоны.
  Target Users: Разработчики, которые изучают устройство репозитория и разбирают поведение кода по записям локальных тестов.
  Primary Workflow: Q-001 закрепляет 3D-вкладку Organism в X-Ray. DEC-004 закрепляет импорт, воспроизведение и сравнение двух записей на одном снимке. X-Ray уже открывает исходник на выбранной строке. [CodeAndXRayCoordinator.swift](/Users/boris/github.com/MarkView/MarkView/Models/Architecture/CodeAndXRayCoordinator.swift:677)
  Permissions: Нужен локальный доступ к выбранному репозиторию и файлам записей тестов.
  Failure Scenarios: При неполной привязке спан отображается с доступной точностью до файла или модуля. Ненаблюдавшиеся участки отображаются как пробелы, неоднозначное сопоставление элементов между ревизиями — как удаление и добавление.
  Data Model: "DEC-001 и DEC-003 закрепляют модель для любого языка: модули, файлы, распознанные функции и зависимости, которые разрешает X-Ray. Снимок привязан к Git-ревизии, записи прогонов используют его геометрию."
  Notifications: Состояние построения карты и импорта видно в самой вкладке.
  Security: Исходники и записи обрабатываются локально. Для открытия исторического исходника есть прецедент в PR X-Ray. [ChangeReviewStore.swift](/Users/boris/github.com/MarkView/MarkView/Models/Architecture/ChangeReviewStore.swift:154)
  Analytics: OpenTelemetry используется для разбора выполнения тестируемого кода.
  Dependencies: X-Ray уже использует сканер исходников и 2D-граф на Cytoscape и ELK. Записи OpenTelemetry поступают из локальных тестов проекта. Согласование Three.js остаётся открытым в DEC-005. [Architecture and X-Ray](/Users/boris/github.com/MarkView/docs/architecture/modules/architecture-and-xray.md:230)
  Acceptance Criteria: REQ-001–REQ-006 задают проверки на нескольких языках, сохранение геометрии и открытие исходника на записанной ревизии. Q-002 закрепляет приёмку на одном сервисе команды с двумя платёжными прогонами. В спецификации 30 FPS на ~100 000 строк сохраняю как предложенный ориентир прототипа. [REQ-002](/Users/boris/github.com/MarkView/docs/features/code-organism/requirements/REQ-002.md:28)
questions_left: 0
issue: "#509"
updated: 2026-12-10
---

# Code Organism

## Idea

Show a local repository in any programming language as a living organism: modules are organs, files and functions are cells inside them, and dependencies are vessels between organs. The organism keeps its shape across sessions and commits, so a developer learns the geography of a system once and recognizes it afterwards. Every organ, cell and vessel opens the exact source behind it.

On top of the same organism, recorded executions (OpenTelemetry traces from local tests) replay as light pulses. Two runs that reference the same source snapshot can be compared in one view, down to the span and the exact source line used by the test, even after further working-tree edits.

The original request used a Go payment service with two test runs as its example. The feature is not tied to Go: Go, Python, Swift or any other language MarkView opens gets the same organism, at the precision MarkView recognizes for that language (DEC-001).

## Problem

MarkView can show source structure and infer workflows from code, but its graphs are flat and are laid out again as the view changes. A developer cannot learn the shape of a repository once and recognize it the next day or after the next commit. Nor can they see a real execution (its timing, its retries, the point where two runs diverge) on that same shape and follow it to the source. This has to work for whatever language the repository is written in, as the rest of MarkView does.

## Scope

In scope — a local repository in any language MarkView opens; an Organism view in X-Ray with modules, files, recognized functions and the dependencies X-Ray resolves; source snapshots with stable positions and camera, including distinct snapshots that capture the exact source used by tests run with local edits, including any untracked files those tests use; import of OpenTelemetry spans recorded by local tests, bound to the corresponding source snapshot, with replay and two-trace comparison on that snapshot. MarkView defines one OpenTelemetry instrumentation profile for separate message send and receive events, explicitly linked retry attempts, and recorded waiting intervals. Import preserves the events, attributes, timestamps, and span links used to replay those signals. For each span, MarkView tries a valid project-configured service-and-operation mapping to a module, file, or function first, then the span's standard code attributes, then a valid service-only mapping to a single module. The imported recording stores the mappings used so later project configuration edits cannot change replay. Spans without a unique target remain visible on the timeline without a map highlight and are distinguished from gaps in observation. Acceptance uses two payment runs from one instrumented team service. The service team produces recordings that conform to the MarkView profile through instrumentation or export conversion. Out of scope — a function-level call graph and interface dispatch (a later step, DEC-003), multi-service deployments, live production trace collection, comparison across different snapshots, and reconstruction of internal calls from uninstrumented execution.

## Existing behaviour

- X-Ray already offers Code, Structure and Process views. Code groups source by responsibility, Structure shows folders, files and imports, and Process presents source-derived workflows with drill-down and citations. (`docs/architecture/modules/architecture-and-xray.md`)
- The scanner walks the files of every code language MarkView recognizes and organizes its graph around folders, files and imports. It resolves import statements for 12 languages (JavaScript, TypeScript, HTML, Python, Go, Rust, C, C++, Objective-C, Objective-C++, Ruby, Swift) and type-name references for Swift, Java, Kotlin, Scala, C#, Dart and Objective-C. Its metrics find function declarations in 19 languages. (`MarkView/Models/Architecture/ArchitectureScanner.swift`)
- The existing Trace a Scenario action uses DiagramAI to infer a sequence from selected source files, validates source citations and saves the resulting sequence. (`MarkView/Models/Architecture/ArchitectureStore.swift`)
- X-Ray renders a 2D Cytoscape graph with ELK layout, zoom and expandable containers. The renderer can reuse node positions within a render cycle and can run layout again as the view changes. (`MarkView/Resources/Editor/js/markview-architecture-graph.js`)
- X-Ray already opens source files at a selected line or range through the native workspace. (`MarkView/Models/Architecture/CodeAndXRayCoordinator.swift`)
- PR X-Ray already materializes source from a fetched PR head or a deletion baseline into a local cache for the source viewer. (`MarkView/Models/Architecture/ChangeReviewStore.swift`)
- End-to-End QA records its own web, native and HTTP API scenario runs, with run reports and video evidence. The documented run workflow is separate from importing OpenTelemetry spans recorded by a project's own tests. (`docs/architecture/modules/end-to-end-qa.md`)
