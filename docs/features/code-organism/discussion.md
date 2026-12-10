# Discussion — Code Organism

### Boris Tsekinovsky · 2026-12-10

Я бы не стал привязывать это к Go коду. Go был примером, как мы можем это использовать. Это должно работать на любой код абсолютно. Python, Go, Swift, все что угодно, абсолютно любую вещь, как сейчас. Я бы назвал эту фичу как бы больше... Ну, даже не знаю, наверное... В общем, я подумаю, как ее еще назвать, эту фичу. Но это точно не Go Execution Plan.

### AI · 2026-12-10

Фиксирую поддержку репозиториев на любом языке. Go оставляем примером для сценария с платежом. Название пока открыто.

**Какой минимум должен работать в первой версии для любого языка?**

- **A. Карта файлов и папок.** Трасса подсвечивает файл и открывает записанную строку, если инструментация передала путь и строку. Анализ функций и вызовов можно добавлять по мере поддержки языков.
- **B. Карта функций и вызовов.** Для каждого языка сразу нужны функции, связи между ними и привязка трассы к функциям. Тогда нужно уточнить, откуда брать эти данные для произвольного языка.

Я бы выбрал **A**. Так можно проверить единый сценарий на Go, Python и Swift, а более точную навигацию принимать отдельно.

### Answer to Q-001 · 2026-12-10

Где разработчик должен открывать 3D-карту в первой версии?

A: a new Organism view in X-Ray, next to Code, Structure and Process; selecting a cell opens the source in MarkView's source viewer.

### Claude Code · 2026-12-09 · 2026-12-10

Boris asked to rework the feature: it must support every programming language, and it is above all an organic view of the repository's code. Agreed with Boris:

- Name: Code Organism (DEC-002).
- Minimum for every language (the A/B question above): organs are modules, cells are files, function cells wherever MarkView recognizes the language's declarations, vessels from the imports and type references X-Ray already resolves; a call graph comes later (DEC-003).
- Execution traces stay as the second layer of this feature, mapped through the standard OpenTelemetry code attributes so any language works (DEC-004).
- The organism opens as a new view in X-Ray (Q-001).

REQ-001 to REQ-006 were rewritten without Go-specific inputs. Proposed, not decided: Three.js bundled through tools/web-vendor (DEC-005), a new library that needs Boris's approval.

### Answer to Q-002 · 2026-12-10

Должен ли инструментированный пример входить в поставку прототипа или достаточно провести приёмку на одном сервисе команды?

B: accept the prototype on one chosen, instrumented team service; no example project is shipped with the feature.

### AI updated the requirements · 2026-12-10

DEC-006 written into REQ-004.

### AI updated the requirements · 2026-12-10

DEC-007 written into REQ-001, REQ-003, REQ-004, REQ-006, the overview.

### AI updated the requirements · 2026-12-10

DEC-008 written into REQ-004, REQ-005, the overview.

### AI updated the requirements · 2026-12-10

DEC-009 written into REQ-004, REQ-005, REQ-006, the overview.

### AI updated the requirements · 2026-12-10

DEC-010 written into REQ-004, REQ-006.

### AI updated the requirements · 2026-12-10

DEC-011 written into REQ-002, REQ-003.
