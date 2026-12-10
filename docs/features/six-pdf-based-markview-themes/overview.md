---
type: feature
id: six-pdf-based-markview-themes
title: Six PDF-Based MarkView Themes
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-10
provenance: Created from the feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: known
  Data Model: known
  Notifications: n/a
  Security: n/a
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
understanding_notes:
  Problem: Шесть выбранных палитр из bonus.pdf заменяют девять штатных пресетов, постоянно доступных в списке.
  Target Users: Пользователи MarkView, которые выбирают оформление рабочего окна.
  Primary Workflow: В существующем списке можно просмотреть и выбрать тему для окна, изменить акцент и сбросить его.
  Permissions: Для выбора встроенной темы действуют текущие разрешения приложения.
  Failure Scenarios: Если сохранённая тема недоступна, MarkView показывает Classic Dark, сохраняет выбор и сообщает об этом в списке тем.
  Data Model: Тема и акцент восстанавливаются для каждого окна. Новые окна наследуют последние настройки оформления.
  Notifications: Сообщение о недоступной теме уже предусмотрено в списке тем.
  Security: Шесть пресетов используют существующий каталог тем.
  Analytics: Задача ограничена оформлением окон.
  Dependencies: Исходные цвета сверены с bonus.pdf. System следует оформлению macOS через Classic Light и Classic Dark.
  Acceptance Criteria: Режим каждой темы утверждён ответом B. Для основного текста действует порог контрастности 4,5:1 на поверхностях, охваченных текущими проверками.
questions_left: 0
issue: "#506"
---

# Six PDF-Based MarkView Themes

## Idea

Add six window themes based on selected palettes from bonus.pdf to MarkView’s theme picker alongside the nine existing bundled presets.

## Problem

MarkView users cannot currently select the six requested PDF palettes as workspace themes.

## Scope

In scope — Add six coordinated palettes across the surfaces already themed per window: The Great Wave, Modern Matcha Cafe, Earthen Wall, Spring Dawn, Rainy Season, and Maple Leaf Hunting. Retain all nine regularly listed bundled presets and preserve the established System, Classic, and user-installed theme behavior.

Out of scope — The other four PDF palettes, PDF export appearance, typography and layout changes, and new theme customization controls.

## Existing behaviour

- The nine regularly listed bundled presets are Darcula, Midnight, Graphite, Tokyo Night, Carbon Red, Nord, Forest, Paper, and Daylight. Classic Light and Classic Dark appear as picker choices only while explicitly active. (`MarkView/Resources/Themes/`)
- The catalog loads bundled and user-installed themes. System follows macOS through Classic Light and Classic Dark. An unavailable saved theme displays as Classic Dark, keeps its saved selection, and is reported in the picker. (`MarkView/Models/Appearance/ThemeCatalog.swift`)
- An accepted product decision preserves the Classic appearances for legacy selections and keeps System tied to macOS appearance. (`docs/features/per-window-themes/decisions/DEC-004.md`)
- The existing picker previews themes and lets users select a preset, customize its accent, and reset the accent. (`MarkView/Views/Appearance/ThemePickerView.swift`)
- Theme and accent preferences are restored per window. New windows inherit the last theme and accent preferences. The same theme definition supplies colors to the native window and its web views. (`MarkView/Models/Appearance/WindowTheme.swift`)
- Existing theme checks cover picker behavior, shared native and web base colors, and contrast, including a 4.5:1 minimum for body text on the tested surfaces. (`MarkViewHostedTests/WorkspaceAppearanceHostTests.swift`)
