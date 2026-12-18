# Discussion — Required HTML previews for UI features

### AI updated the requirements · 2026-12-18

DEC-001 written into the overview.

### AI updated the requirements · 2026-12-18

DEC-002 written into the overview.

### AI updated the requirements · 2026-12-18

DEC-003 written into the overview.

### AI updated the requirements · 2026-12-18

DEC-004 written into the overview.

### Agent · 2026-12-18

Implementation notes (branch feat/required-html-previews-for-ui-features).

How the specification is built:
- I-1: the overview's front matter records `ui_change: yes|no`. No record plus a status at ready or later = ready before the rule, exempt (DEC-003). No record before ready = the step to ready is refused until the feature says whether it changes the UI. Applying decisions that change the UI records `yes`, which ends the exemption.
- I-2: Quick Feature asks the assistant whether the request changes the UI, takes an attached HTML file (with attached CSS/JS/images) as the preview or generates `preview/index.html`, links it from a `## Preview` section, and goes to ready through the lifecycle. A failed generation or check leaves a draft and names the problem.
- I-3: Prototype Studio's Create feature copies the prototype's `site/` to `<feature>/preview/` and reaches ready through the lifecycle instead of writing the status.
- I-4: one lifecycle condition, `html-preview`, on every step to the ready status and every start, so the status menu, Mark Ready, the project tools, Implement with AI, Cockpit and the flow tools share one check (DEC-004: only that the link opens a local HTML file inside the feature folder). A person may force it with a reason (DEC-007).
- I-5: the hand-off sheet shows a reminder with Open preview (DEC-005). When applied decisions change the UI, MarkView's own preview is regenerated; a preview supplied by the author is left alone and a note asks to update it.

Known limits:
- A requirement edited by an agent through markview_update_object is not classified as a UI change automatically; the agent passes `changes_ui` to markview_update_feature.
- Whether the preview shows every component, screen and state (AC-003) is the reviewer's judgement; nothing automated checks it (DEC-004, DEC-005).
- UI Studio features record a UI change and need no preview (DEC-006).
