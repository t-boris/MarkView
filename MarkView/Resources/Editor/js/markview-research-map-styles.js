// Research map: the stylesheet of the map, its panel and its dialogs, added to the page once.
(function (A) {
    'use strict';
    if (!A.ready) return;   // the page has no editor area, or no layout engine (the first part returned early): nothing to set up
    const { PANEL_DEFAULT, PANEL_MIN } = A;

    // ---- styles --------------------------------------------------------------------------------------------------------
    const css = `
    .rm-root { display: none; flex: 1; min-width: 0; min-height: 0; flex-direction: column; position: relative; overflow: hidden; background: var(--rm-page); color: var(--rm-ink); font-family: var(--font-sans); font-size: calc(12px * var(--ui-scale, 1)); line-height: 1.5;
        --rm-page: var(--bg-primary); --rm-bar: var(--bg-secondary); --rm-line: var(--border-color); --rm-ink: var(--text-primary); --rm-muted: var(--text-secondary);
        --rm-dots: var(--cv-grid-dot, rgba(255, 255, 255, 0.055)); --rm-chip: var(--bg-tertiary); --rm-field: var(--bg-primary);
        --rm-hover: var(--toolbar-hover-bg); --rm-icon-fg: var(--toolbar-text); --rm-active: var(--rm-active-bg); --rm-primary: var(--rm-primary-bg); --rm-primary-hover: var(--rm-primary-hover-bg); --rm-danger: var(--rm-danger-bg); --rm-focus: var(--accent-primary);
        --rm-warn-bg: rgba(206, 145, 120, 0.16); --rm-warn-fg: var(--accent-warning); --rm-error: var(--accent-danger); --rm-pop: var(--shadow-lg); --rm-badge-ink: #1e1e1e;
        --b0: #569cd6; --b1: #4ec9b0; --b2: #c586c0; --b3: #dcdcaa; --b4: #ce9178; --b5: #9cdcfe; }
    html[data-theme="light"] .rm-root {
        --rm-warn-bg: rgba(176, 136, 0, 0.14); --rm-pop: 0 4px 14px rgba(0, 0, 0, 0.18); --rm-badge-ink: #ffffff;
        --b0: #0366d6; --b1: #22863a; --b2: #8250df; --b3: #9a6700; --b4: #cf4a1a; --b5: #0a7ea4; }
    .rm-root.visible { display: flex; }
    .rm-root [hidden] { display: none !important; }
    .rm-root button { font: inherit; }
    .rm-toolbar { position: relative; display: flex; align-items: center; gap: 4px; padding: 3px 8px; min-height: calc(32px * var(--ui-scale, 1)); background: var(--rm-bar); border-bottom: 1px solid var(--rm-line); flex: none; }
    .rm-tool { position: relative; display: inline-grid; place-items: center; flex: none; width: calc(26px * var(--ui-scale, 1)); height: calc(26px * var(--ui-scale, 1)); padding: 0; border: 0; border-radius: 3px; background: transparent; color: var(--rm-icon-fg); cursor: pointer; transition: background .15s, color .15s; }
    .rm-tool:hover:not(:disabled) { background: var(--rm-hover); color: var(--rm-ink); }
    .rm-tool svg { width: 15px; height: 15px; }
    .rm-tool .rm-count { position: absolute; top: -3px; right: -3px; min-width: 14px; height: 14px; padding: 0 3px; border-radius: 7px; background: var(--rm-primary); color: var(--on-rm-primary); font-size: 9px; line-height: 14px; text-align: center; }
    .rm-tbtn { flex: none; display: inline-flex; align-items: center; gap: 4px; height: calc(24px * var(--ui-scale, 1)); padding: 0 8px; border: 1px solid transparent; border-radius: 3px; background: transparent; color: var(--rm-icon-fg); font-size: calc(11px * var(--ui-scale, 1)); white-space: nowrap; cursor: pointer; transition: background .15s, color .15s; }
    .rm-tbtn:hover:not(:disabled) { background: var(--rm-hover); color: var(--rm-ink); }
    .rm-tbtn[aria-expanded="true"] { background: var(--rm-hover); color: var(--rm-ink); }
    .rm-tbtn svg { width: 12px; height: 12px; }
    .rm-tsep { flex: none; width: 1px; height: 14px; margin: 0 3px; background: var(--rm-line); }
    /* The Map | View | Source switch (REQ-010) sits in the map toolbar and in the top bar, so it uses the application's tokens only. */
    .mv-modes { display: inline-flex; flex: none; overflow: hidden; border: 1px solid var(--border-color); border-radius: 4px; background: var(--bg-primary); }
    .mv-modes[hidden] { display: none; }
    .mv-modes.mv-modes button { height: calc(22px * var(--ui-scale, 1)); width: auto; min-width: 0; padding: 0 10px; border: 0; border-left: 1px solid var(--border-color); border-radius: 0; background: transparent; color: var(--text-secondary); font: inherit; font-size: calc(11px * var(--ui-scale, 1)); cursor: pointer; }
    .mv-modes.mv-modes button:first-child { border-left: 0; }
    .mv-modes.mv-modes button:hover { background: var(--bg-tertiary); color: var(--text-primary); }
    .mv-modes.mv-modes button[aria-pressed="true"] { background: var(--accent-fill); color: var(--on-accent); }
    .mv-modes.mv-modes button:focus-visible { outline: 2px solid var(--accent-primary); outline-offset: -2px; }
    .wysiwyg-toolbar > .mv-modes { margin-right: 6px; }
    /* The View of a map is read only: the formatting buttons (all call fmt*) have nothing to act on. */
    body.rm-view-readonly .wysiwyg-toolbar > button[onclick^="fmt"], body.rm-view-readonly .wysiwyg-toolbar > .sep { display: none; }
    .rm-heading { display: flex; flex-direction: column; flex: 1; min-width: 0; margin-left: 4px; line-height: 1.25; }
    .rm-heading strong { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 1.05em; font-weight: 600; }
    .rm-heading span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--rm-muted); font-size: .9em; }
    .rm-heading span:empty { display: none; }
    .rm-zoom { min-width: 3.2em; text-align: center; color: var(--rm-muted); font-variant-numeric: tabular-nums; }
    .rm-status { display: inline-flex; align-items: center; gap: 8px; min-width: 0; max-width: 40%; padding: 2px 3px 2px 10px; border: 1px solid var(--rm-line); border-radius: 999px; background: var(--rm-chip); font-size: .95em; }
    .rm-status.warn { border-color: transparent; background: var(--rm-warn-bg); color: var(--rm-warn-fg); }
    .rm-status[hidden] { display: none; }
    .rm-status-text { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .rm-elapsed { color: var(--rm-muted); font-variant-numeric: tabular-nums; }
    .rm-spin { flex: none; width: 11px; height: 11px; border: 2px solid var(--accent-primary); border-right-color: transparent; border-radius: 50%; animation: rm-spin .9s linear infinite; }
    @keyframes rm-spin { to { transform: rotate(360deg); } }
    .rm-chip-btn { flex: none; display: inline-flex; align-items: center; gap: 4px; padding: 1px 9px; border: 0; border-radius: 999px; background: transparent; color: var(--rm-ink); cursor: pointer; }
    .rm-chip-btn:hover { background: var(--rm-hover); }
    .rm-chip-btn svg { width: 10px; height: 10px; }
    .rm-popover { position: absolute; z-index: 20; top: calc(100% + 4px); right: 8px; width: min(420px, 80%); max-height: 50vh; overflow: auto; padding: 8px 12px; border: 1px solid var(--rm-line); border-radius: 6px; background: var(--rm-bar); box-shadow: var(--rm-pop); }
    .rm-popover h3 { margin: 0 0 4px; font-size: .9em; color: var(--rm-muted); font-weight: 600; }
    .rm-popover ol { margin: 0; padding-left: 20px; }
    .rm-popover li { margin: 3px 0; overflow-wrap: anywhere; }
    .rm-exportmenu { position: absolute; z-index: 20; top: calc(100% + 2px); right: 8px; display: flex; flex-direction: column; min-width: 190px; padding: 4px; border: 1px solid var(--rm-line); border-radius: 6px; background: var(--rm-bar); box-shadow: var(--rm-pop); }
    .rm-workspace { display: flex; flex: 1; min-height: 0; --rm-panel-width: ${PANEL_DEFAULT}px; }
    .rm-left { position: relative; display: flex; flex: 1; min-width: 0; flex-direction: column; }
    .rm-viewport { position: relative; flex: 1; overflow: hidden; touch-action: none; cursor: grab; background-color: var(--rm-page); background-image: radial-gradient(var(--rm-dots) 1px, transparent 1px); background-size: 24px 24px; outline: none; }
    .rm-viewport.is-panning { cursor: grabbing; }
    .rm-world { position: absolute; left: 0; top: 0; width: 1px; height: 1px; transform-origin: 0 0; }
    .rm-lines { position: absolute; left: 0; top: 0; overflow: visible; pointer-events: none; }
    .rm-loading { position: absolute; inset: 0; display: grid; place-items: center; color: var(--rm-muted); pointer-events: none; }
    .rm-loading:empty { display: none; }
    .rm-hint { position: absolute; left: 10px; bottom: 8px; padding: 3px 8px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-bar); color: var(--rm-muted); font-size: .92em; pointer-events: none; }
    .rm-readout { position: absolute; right: 10px; bottom: 8px; padding: 3px 8px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-bar); color: var(--rm-muted); font-size: .92em; font-variant-numeric: tabular-nums; pointer-events: none; }
    .rm-readout[hidden] { display: none; }
    .rm-node-wrap { position: absolute; transform: translate(-50%, -50%); z-index: 1; width: max-content; max-width: 220px; }
    .rm-node-wrap.menu-open { z-index: 4; }
    .rm-node { position: relative; display: block; min-width: 96px; max-width: 220px; margin: 0; padding: 7px 26px 7px 11px; border: 1px solid var(--rm-line); border-left: 3px solid var(--branch, var(--b0)); border-radius: 6px; background: var(--rm-bar); color: var(--rm-ink);
        box-shadow: var(--shadow-sm); text-align: left; white-space: normal; overflow-wrap: anywhere; line-height: 1.35; font-size: calc(12px * var(--ui-scale, 1)); font-weight: 500; cursor: grab; touch-action: none; -webkit-user-select: none; user-select: none; }
    .rm-node:active { cursor: grabbing; }
    .rm-node.root { min-width: 150px; padding: 10px 26px 10px 13px; border-radius: 8px; background: var(--rm-chip); font-size: calc(14px * var(--ui-scale, 1)); font-weight: 600; box-shadow: var(--shadow-md); }
    .rm-lead { display: inline-flex; align-items: center; gap: 4px; margin-right: 6px; vertical-align: middle; }
    .rm-lead[hidden], .rm-badge[hidden], .rm-glyph[hidden] { display: none; }
    .rm-badge { display: inline-grid; place-items: center; min-width: 1.5em; height: 1.5em; padding: 0 .4em; border-radius: .75em; background: var(--branch, var(--b0)); color: var(--badge-ink, var(--rm-badge-ink)); font-size: .85em; font-weight: 700; font-variant-numeric: tabular-nums; line-height: 1; }
    .rm-glyph { display: inline-grid; place-items: center; width: 1.25em; height: 1.25em; color: var(--branch, var(--b0)); font-size: 1.05em; line-height: 1; }
    .rm-glyph svg { width: 100%; height: 100%; }
    /* The picture of a node (REQ-017): small, beside the icon, before the title. */
    .rm-thumb { display: block; width: 30px; height: 30px; object-fit: cover; border-radius: 5px; border: 1px solid var(--rm-line); background: var(--rm-page); }
    .rm-thumb[hidden] { display: none; }
    .rm-body { position: relative; z-index: 1; display: block; min-width: 0; }
    /* A given width: the wrap is exactly that wide and the title wraps in it. A given height or a shape: the card is a column that centres its title. */
    .rm-node-wrap.has-w { max-width: none; }
    .rm-node-wrap.has-w .rm-node { width: 100%; min-width: 0; max-width: none; }
    .rm-node.boxed { display: flex; flex-direction: column; justify-content: center; }
    .rm-node-wrap.visual { max-width: 320px; }
    .rm-node.is-visual, .rm-node.root.is-visual { min-width: 150px; max-width: 320px; padding: 6px 26px 6px 8px; }
    .rm-node.is-visual .rm-lead, .rm-node.is-visual .rm-label { display: none; }
    .rm-vis { display: block; line-height: 0; }
    .rm-vis[hidden] { display: none; }
    .rm-vis svg, .rm-vis img { display: block; max-width: 100%; }
    .rm-vis svg { height: auto; }
    .rm-vis-note { display: block; padding: 6px 4px; line-height: 1.4; font-size: .85em; color: var(--rm-muted); }
    .rm-vis.error .rm-vis-note { color: var(--rm-error); }
    /* Shapes (REQ-009, DEC-012). The rounded rectangle is the default look and has no class; the rectangle keeps the branch stripe. */
    .rm-node-wrap.shape-rectangle .rm-node { border-radius: 0; }
    .rm-node-wrap.shape-pill .rm-node, .rm-node-wrap.shape-ellipse .rm-node { border: 1.5px solid var(--branch, var(--b0)); }
    .rm-node-wrap.shape-pill .rm-node { border-radius: 999px; padding: 7px 30px 7px 18px; }
    .rm-node-wrap.shape-pill .rm-node.root { padding: 10px 32px 10px 22px; }
    .rm-node-wrap.shape-ellipse .rm-node { border-radius: 50%; align-items: center; padding: 0 6px; text-align: center; }
    .rm-node-wrap.shape-diamond .rm-node { align-items: center; padding: 0 6px; border: 0; background: transparent !important; box-shadow: none !important; text-align: center; }
    .rm-node-wrap.shape-pill .rm-node[aria-pressed="true"], .rm-node-wrap.shape-ellipse .rm-node[aria-pressed="true"] { border-color: var(--accent-primary); }
    .rm-shape { position: absolute; left: 0; top: 0; width: 100%; height: 100%; overflow: visible; pointer-events: none; filter: drop-shadow(0 1px 2px rgba(0, 0, 0, .35)); }
    .rm-shape polygon { fill: var(--rm-bar); stroke: var(--branch, var(--b0)); stroke-width: 2; stroke-linejoin: round; vector-effect: non-scaling-stroke; }
    .rm-node.root .rm-shape polygon { fill: var(--rm-chip); }
    .rm-node.has-color .rm-shape polygon { fill: var(--tint-dark); }
    html[data-theme="light"] .rm-node.has-color .rm-shape polygon { fill: var(--tint); }
    .rm-node[aria-pressed="true"] .rm-shape polygon { stroke: var(--accent-primary); stroke-width: 3; }
    .rm-node-wrap.shape-pill .rm-tri { top: 50%; right: 8px; transform: translateY(-50%); }
    .rm-node-wrap.shape-ellipse .rm-tri { top: 11%; right: 13%; }
    .rm-node-wrap.shape-diamond .rm-tri { top: calc(25% - 9px); right: calc(25% - 10px); }
    /* Resize handles of the selected node: knobs on the corners, invisible bars along the edges (so the fold toggle keeps the middle of the bottom edge). They keep their size on screen at any zoom. */
    .rm-handle { position: absolute; z-index: 3; touch-action: none; }
    .rm-handle[hidden] { display: none; }
    /* The arrow on the outer edge of a node: drag it onto another node to make that node a child of this one (REQ-015). It keeps its size on screen at any zoom. */
    .rm-arrow { position: absolute; top: 50%; right: calc(-25px * var(--rm-inv, 1)); z-index: 3; display: grid; place-items: center; width: calc(18px * var(--rm-inv, 1)); height: calc(18px * var(--rm-inv, 1)); margin-top: calc(-9px * var(--rm-inv, 1)); padding: 0; border: 1px solid var(--rm-line); border-radius: 50%; background: var(--rm-bar); color: var(--rm-muted); font-size: calc(11px * var(--rm-inv, 1)); line-height: 1; cursor: crosshair; opacity: 0; transition: opacity .12s, color .12s, border-color .12s; touch-action: none; }
    .rm-arrow::before { content: ''; position: absolute; top: 0; bottom: 0; left: calc(-8px * var(--rm-inv, 1)); width: calc(8px * var(--rm-inv, 1)); } /* bridges the gap to the node, so the hover is not lost on the way */
    .rm-node-wrap.arrow-left .rm-arrow { right: auto; left: calc(-25px * var(--rm-inv, 1)); transform: scaleX(-1); }
    .rm-node-wrap:hover .rm-arrow, .rm-node-wrap.selected .rm-arrow, .rm-node-wrap.connect-from .rm-arrow { opacity: 1; }
    .rm-arrow:hover, .rm-node-wrap.connect-from .rm-arrow { color: var(--accent-primary); border-color: var(--accent-primary); }
    .rm-node-wrap.connect-ok .rm-node { outline: 2px solid var(--accent-primary); outline-offset: 2px; }
    .rm-node-wrap.connect-no { opacity: .45; }
    .rm-viewport.is-connecting, .rm-viewport.is-connecting .rm-node { cursor: crosshair; }
    .rm-lines path[data-line="link-hit"] { fill: none; stroke: transparent; stroke-width: 14px; vector-effect: non-scaling-stroke; pointer-events: stroke; cursor: pointer; }
    .rm-lines path[data-line="connect"] { stroke: var(--accent-primary); stroke-dasharray: 3 5; }
    .rm-linkx { position: absolute; z-index: 4; transform: translate(-50%, -50%); display: grid; place-items: center; width: calc(20px * var(--rm-inv, 1)); height: calc(20px * var(--rm-inv, 1)); padding: 0; border: 1px solid var(--accent-primary); border-radius: 50%; background: var(--rm-bar); color: var(--rm-ink); cursor: pointer; box-shadow: var(--rm-pop); }
    .rm-linkx:hover { background: var(--rm-hover); }
    .rm-linkx svg { width: calc(10px * var(--rm-inv, 1)); height: calc(10px * var(--rm-inv, 1)); }
    .rm-handle[data-h="n"], .rm-handle[data-h="s"] { left: calc(10px * var(--rm-inv, 1)); right: calc(10px * var(--rm-inv, 1)); height: calc(8px * var(--rm-inv, 1)); cursor: ns-resize; }
    .rm-handle[data-h="n"] { top: calc(-4px * var(--rm-inv, 1)); }
    .rm-handle[data-h="s"] { bottom: calc(-4px * var(--rm-inv, 1)); }
    .rm-handle[data-h="e"], .rm-handle[data-h="w"] { top: calc(10px * var(--rm-inv, 1)); bottom: calc(10px * var(--rm-inv, 1)); width: calc(8px * var(--rm-inv, 1)); cursor: ew-resize; }
    .rm-handle[data-h="e"] { right: calc(-4px * var(--rm-inv, 1)); }
    .rm-handle[data-h="w"] { left: calc(-4px * var(--rm-inv, 1)); }
    .rm-handle[data-h="nw"], .rm-handle[data-h="ne"], .rm-handle[data-h="se"], .rm-handle[data-h="sw"] { box-sizing: border-box; width: calc(10px * var(--rm-inv, 1)); height: calc(10px * var(--rm-inv, 1)); border: 1.5px solid var(--accent-primary); border-radius: 2px; background: var(--rm-bar); }
    .rm-handle[data-h="nw"] { top: calc(-5px * var(--rm-inv, 1)); left: calc(-5px * var(--rm-inv, 1)); cursor: nwse-resize; }
    .rm-handle[data-h="ne"] { top: calc(-5px * var(--rm-inv, 1)); right: calc(-5px * var(--rm-inv, 1)); cursor: nesw-resize; }
    .rm-handle[data-h="sw"] { bottom: calc(-5px * var(--rm-inv, 1)); left: calc(-5px * var(--rm-inv, 1)); cursor: nesw-resize; }
    .rm-handle[data-h="se"] { bottom: calc(-5px * var(--rm-inv, 1)); right: calc(-5px * var(--rm-inv, 1)); cursor: nwse-resize; }
    /* An ellipse and a diamond do not fill their box: a thin frame ties the handles to the selected shape. */
    .rm-node-wrap.selected.shape-ellipse::before, .rm-node-wrap.selected.shape-diamond::before { content: ''; position: absolute; left: 0; top: 0; right: 0; bottom: 0; border: 1px dashed var(--accent-primary); opacity: .55; pointer-events: none; }
    .rm-handle[data-h="n"]:hover::after, .rm-handle[data-h="s"]:hover::after { content: ''; position: absolute; left: 0; right: 0; top: 50%; height: 2px; margin-top: -1px; background: var(--accent-primary); }
    .rm-handle[data-h="e"]:hover::after, .rm-handle[data-h="w"]:hover::after { content: ''; position: absolute; top: 0; bottom: 0; left: 50%; width: 2px; margin-left: -1px; background: var(--accent-primary); }
    .rm-node.has-color { background: var(--tint-dark); }
    html[data-theme="light"] .rm-node.has-color { background: var(--tint); }
    .rm-node[aria-pressed="true"] { border-color: var(--accent-primary); border-left-color: var(--branch, var(--b0)); box-shadow: 0 0 0 1px var(--accent-primary); }
    .rm-tri { position: absolute; top: 3px; right: 3px; z-index: 2; display: grid; place-items: center; width: 20px; height: 18px; padding: 0; border: 0; border-radius: 3px; background: transparent; color: var(--rm-ink); opacity: .55; cursor: pointer; font-size: 14px; line-height: 1; letter-spacing: -1px; }
    .rm-tri:hover, .rm-node-wrap.menu-open .rm-tri { opacity: 1; background: var(--rm-hover); }
    .rm-fold { position: absolute; left: 50%; bottom: -9px; z-index: 2; transform: translateX(-50%); display: inline-flex; align-items: center; justify-content: center; gap: 2px; min-width: 18px; height: 18px; padding: 0 5px; border: 1px solid var(--rm-line); border-radius: 9px; background: var(--rm-bar); color: var(--rm-muted); font-size: 10px; line-height: 1; cursor: pointer; }
    .rm-fold:hover { background: var(--rm-hover); color: var(--rm-ink); }
    .rm-fold.folded { border-color: var(--branch, var(--b0)); color: var(--rm-ink); }
    .rm-fold svg { width: 9px; height: 9px; }
    .rm-actions { position: absolute; z-index: 30; display: flex; flex-direction: column; min-width: 210px; max-height: calc(100% - 12px); overflow: auto; padding: 4px; border: 1px solid var(--rm-line); border-radius: 6px; background: var(--rm-bar); box-shadow: var(--rm-pop); cursor: default; }
    .rm-item { display: flex; align-items: center; gap: 8px; width: 100%; padding: 5px 9px; border: 0; border-radius: 3px; background: transparent; color: var(--rm-ink); text-align: left; white-space: nowrap; cursor: pointer; }
    .rm-item svg { flex: none; width: 14px; height: 14px; color: var(--rm-icon-fg); }
    .rm-item.ai svg { color: var(--accent-primary); }
    .rm-item:hover:not(:disabled) { background: var(--rm-hover); }
    .rm-item.danger { color: var(--accent-danger); }
    .rm-item.danger svg { color: var(--accent-danger); }
    .rm-item:disabled { opacity: .4; cursor: not-allowed; }
    .rm-item .rm-more { margin-left: auto; color: var(--rm-muted); }
    .rm-sep { height: 1px; margin: 4px 2px; background: var(--rm-line); }
    .rm-icon { display: inline-grid; place-items: center; flex: none; width: calc(26px * var(--ui-scale, 1)); height: calc(26px * var(--ui-scale, 1)); padding: 0; border: 0; border-radius: 3px; background: transparent; color: var(--rm-icon-fg); cursor: pointer; transition: background .15s, color .15s; }
    .rm-icon svg { width: 14px; height: 14px; }
    .rm-icon:hover:not(:disabled) { background: var(--rm-hover); color: var(--rm-ink); }
    .rm-layouts { display: flex; flex-direction: column; margin: 2px 0 2px 22px; padding: 2px 0 2px 6px; border-left: 1px solid var(--rm-line); }
    .rm-layouts button { display: flex; align-items: center; gap: 6px; padding: 4px 8px; border: 0; border-radius: 3px; background: transparent; color: var(--rm-ink); text-align: left; white-space: nowrap; cursor: pointer; }
    .rm-layouts button:hover { background: var(--rm-hover); }
    .rm-layouts button[aria-checked="true"] { font-weight: 600; }
    .rm-layouts .rm-check { width: 1em; color: var(--accent-primary); }
    .rm-divider { position: relative; flex: none; width: 5px; margin-left: -2px; border-left: 1px solid var(--rm-line); cursor: col-resize; touch-action: none; }
    .rm-divider:hover, .rm-divider:focus-visible { border-left-color: var(--accent-primary); background: var(--rm-hover); outline: none; }
    .rm-panel { display: flex; flex-direction: column; gap: 10px; flex: none; width: var(--rm-panel-width); min-width: ${PANEL_MIN}px; max-width: 60%; padding: 14px 12px; overflow: auto; background: var(--rm-bar); color: var(--rm-ink); }
    .rm-panel[hidden] { display: none; }
    .rm-panel-body { display: flex; flex: 1; flex-direction: column; gap: 10px; min-height: 0; }
    .rm-panel-body[hidden], .rm-empty[hidden], .rm-section[hidden] { display: none; }
    .rm-empty { margin: 0; color: var(--rm-muted); }
    .rm-panel input, .rm-panel textarea, .rm-dialog input, .rm-dialog textarea, .rm-dialog select { font: inherit; color: var(--rm-ink); }
    .rm-panel .rm-title-input { display: block; flex: none; width: 100%; min-height: 30px; padding: 4px 6px; border: 1px solid transparent; border-radius: 4px; background: transparent; font-size: calc(15px * var(--ui-scale, 1)); font-weight: 600; line-height: 1.3; resize: none; overflow: hidden; outline: none; }
    .rm-panel .rm-title-input:hover { border-color: var(--rm-line); }
    .rm-panel .rm-title-input:focus { border-color: var(--rm-focus); background: var(--rm-field); }
    .rm-error { margin: -4px 0 0; color: var(--rm-error); font-size: .95em; }
    .rm-error:empty { display: none; }
    .rm-ai { display: grid; grid-template-columns: 1fr 1fr; gap: 4px; }
    .rm-ai-btn { display: flex; align-items: center; gap: 5px; min-width: 0; padding: 4px 6px; border: 1px solid var(--rm-line); border-radius: 4px; background: transparent; color: var(--rm-ink); font-size: calc(11px * var(--ui-scale, 1)); text-align: left; white-space: nowrap; cursor: pointer; transition: background .15s; }
    .rm-ai-btn svg { flex: none; width: 13px; height: 13px; color: var(--accent-primary); }
    .rm-ai-label { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
    .rm-ai-btn:hover:not(:disabled) { background: var(--rm-hover); }
    .rm-ai-btn:disabled { opacity: .45; cursor: not-allowed; }
    .rm-ai-note { margin: -4px 0 0; color: var(--rm-muted); font-size: .92em; }
    .rm-ai-note:empty { display: none; }
    .rm-tags { display: flex; flex-wrap: wrap; align-items: center; gap: 4px; }
    .rm-tag { display: inline-flex; align-items: center; gap: 4px; padding: 1px 7px; border: 1px solid var(--rm-line); border-radius: 10px; background: var(--rm-chip); color: var(--rm-ink); font-size: .92em; }
    .rm-tag button { padding: 0; border: 0; background: transparent; color: var(--rm-muted); font-size: 14px; line-height: 1; cursor: pointer; }
    .rm-tag button:hover { color: var(--rm-ink); }
    .rm-tag-input { flex: 1; min-width: 90px; padding: 3px 2px; border: 0; background: transparent; outline: none; }
    .rm-tag-input::placeholder, .rm-desc::placeholder { color: var(--rm-muted); }
    .rm-color-row, .rm-badge-row { display: flex; align-items: center; gap: 8px; color: var(--rm-muted); font-size: .95em; }
    .rm-badge-row { flex-wrap: wrap; gap: 8px 14px; }
    .rm-badge-row .rm-field { display: inline-flex; align-items: center; gap: 6px; }
    .rm-icon-pick, .rm-picture-pick { display: inline-flex; align-items: center; gap: 6px; min-width: 56px; height: 26px; padding: 0 8px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); color: var(--rm-ink); cursor: pointer; }
    .rm-icon-pick:hover, .rm-picture-pick:hover { background: var(--rm-hover); }
    .rm-picture-pick span { max-width: 130px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .rm-picture-thumb { display: block; width: 20px; height: 20px; object-fit: cover; border-radius: 3px; border: 1px solid var(--rm-line); }
    .rm-picture-thumb[hidden] { display: none; }
    .rm-dropzone { display: flex; flex-direction: column; align-items: center; gap: 10px; padding: 16px; border: 1px dashed var(--rm-line); border-radius: 6px; color: var(--rm-muted); text-align: center; outline: none; }
    .rm-dropzone:focus, .rm-dropzone.over { border-color: var(--accent-primary); }
    .rm-picture-preview { max-width: 100%; max-height: 160px; border-radius: 4px; border: 1px solid var(--rm-line); object-fit: contain; }
    .rm-picture-preview[hidden] { display: none; }
    .rm-node-wrap.picture-drop .rm-node { outline: 2px solid var(--accent-primary); outline-offset: 2px; }
    .rm-icon-pick .rm-glyph { color: var(--rm-ink); }
    .rm-number-input { width: 64px; height: 26px; padding: 2px 6px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); font: inherit; color: var(--rm-ink); outline: none; }
    .rm-number-input:focus { border-color: var(--rm-focus); }
    .rm-look-row { display: flex; align-items: center; flex-wrap: wrap; gap: 6px 8px; color: var(--rm-muted); font-size: .95em; }
    .rm-look-row > span:first-child { flex: none; min-width: 3.4em; }
    .rm-seg { display: inline-flex; border: 1px solid var(--rm-line); border-radius: 4px; overflow: hidden; background: var(--rm-field); }
    .rm-seg button { display: inline-grid; place-items: center; min-width: 30px; height: 26px; padding: 0 8px; border: 0; border-left: 1px solid var(--rm-line); background: transparent; color: var(--rm-ink); font: inherit; cursor: pointer; }
    .rm-seg button:first-child { border-left: 0; }
    .rm-seg button:hover { background: var(--rm-hover); }
    .rm-seg button[aria-pressed="true"] { background: var(--accent-fill); color: var(--on-accent); }
    .rm-seg button svg { width: 16px; height: 16px; }
    .rm-dim { display: inline-flex; align-items: center; gap: 4px; }
    .rm-dim input { width: 62px; height: 26px; padding: 2px 6px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); font: inherit; color: var(--rm-ink); outline: none; }
    .rm-dim input:focus { border-color: var(--rm-focus); }
    .rm-dim input::placeholder { color: var(--rm-muted); }
    .rm-icongrid { display: grid; grid-template-columns: repeat(auto-fill, minmax(34px, 1fr)); gap: 4px; }
    .rm-icongrid button { display: grid; place-items: center; height: 34px; padding: 0; border: 1px solid transparent; border-radius: 4px; background: transparent; color: var(--rm-ink); cursor: pointer; }
    .rm-icongrid button:hover { background: var(--rm-hover); }
    .rm-icongrid button[aria-pressed="true"] { border-color: var(--accent-primary); background: var(--rm-active); }
    .rm-icongrid svg { width: 18px; height: 18px; }
    .rm-color-row input[type=color] { width: 30px; height: 24px; padding: 1px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); cursor: pointer; }
    .rm-panel h3 { margin: 6px 0 0; font-size: .82em; font-weight: 600; letter-spacing: .04em; text-transform: uppercase; color: var(--rm-muted); }
    .rm-format { display: flex; flex-wrap: wrap; gap: 2px; }
    .rm-format .rm-icon { font-size: .95em; font-weight: 700; }
    .rm-desc { flex: none; width: 100%; height: 180px; min-height: 80px; box-sizing: border-box; padding: 8px 10px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); line-height: 1.55; resize: vertical; outline: none; }
    .rm-desc:focus { border-color: var(--rm-focus); }
    .rm-visual-pane { display: flex; flex-direction: column; gap: 8px; }
    .rm-visual-pane[hidden], .rm-visual-pane [hidden] { display: none; }
    .rm-vis-panel { padding: 8px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); overflow: auto; max-height: 340px; }
    .rm-vis-panel img { margin: 0 auto; }
    .rm-visual-pane .rm-chip-btn { align-self: flex-start; border: 1px solid var(--rm-line); }
    .rm-visual-pane .rm-vis-source { flex: none; width: 100%; height: 120px; min-height: 60px; box-sizing: border-box; padding: 8px 10px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: .9em; line-height: 1.45; resize: vertical; outline: none; }
    .rm-visual-pane .rm-vis-source:focus { border-color: var(--rm-focus); }
    .rm-visual-pane .rm-image-input { width: 100%; box-sizing: border-box; padding: 6px 8px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); outline: none; }
    .rm-visual-pane .rm-image-input:focus { border-color: var(--rm-focus); }
    .rm-draw-list { display: flex; flex-direction: column; gap: 2px; padding: 4px; border: 1px solid var(--rm-line); border-radius: 4px; }
    .rm-draw-list[hidden] { display: none; }
    .rm-draw-list button { padding: 4px 8px; border: 0; border-radius: 3px; background: transparent; color: var(--rm-ink); text-align: left; cursor: pointer; }
    .rm-draw-list button:hover { background: var(--rm-hover); }
    .rm-icongrid button:focus-visible, .rm-icon-pick:focus-visible, .rm-tool:focus-visible, .rm-icon:focus-visible, .rm-tbtn:focus-visible, .rm-item:focus-visible, .rm-ai-btn:focus-visible, .rm-chip-btn:focus-visible, .rm-fold:focus-visible, .rm-tri:focus-visible, .rm-node:focus-visible { outline: 2px solid var(--rm-focus); outline-offset: 1px; }
    .rm-section { display: flex; flex: none; flex-direction: column; gap: 6px; }
    .rm-list { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 6px; }
    .rm-ev-row { display: flex; flex-direction: column; gap: 3px; padding: 6px 8px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); }
    .rm-ev-chip { align-self: flex-start; padding: 0 7px; border-radius: 999px; background: var(--rm-chip); color: var(--rm-ink); font-size: .8em; font-weight: 600; white-space: nowrap; }
    .rm-ev-chip[data-label="Project fact"] { background: rgba(78, 201, 176, .18); color: #4ec9b0; }
    .rm-ev-chip[data-label="External fact"] { background: rgba(86, 156, 214, .20); color: #7cb7e8; }
    .rm-ev-chip[data-label="AI inference"] { background: rgba(197, 134, 192, .20); color: #d7a0d2; }
    .rm-ev-chip[data-label="Open assumption"] { background: rgba(206, 145, 120, .20); color: #e0a98f; }
    html[data-theme="light"] .rm-ev-chip[data-label="Project fact"] { background: rgba(34, 134, 58, .14); color: #1a6e30; }
    html[data-theme="light"] .rm-ev-chip[data-label="External fact"] { background: rgba(3, 102, 214, .12); color: #0550ae; }
    html[data-theme="light"] .rm-ev-chip[data-label="AI inference"] { background: rgba(130, 80, 223, .14); color: #6a3fc0; }
    html[data-theme="light"] .rm-ev-chip[data-label="Open assumption"] { background: rgba(176, 136, 0, .16); color: #7a5f00; }
    .rm-ev-text { overflow-wrap: anywhere; }
    .rm-ev-source { align-self: flex-start; max-width: 100%; padding: 0; border: 0; background: transparent; color: var(--accent-primary); font-size: .92em; text-align: left; text-decoration: underline; overflow-wrap: anywhere; cursor: pointer; }
    .rm-conn-row { display: flex; align-items: center; gap: 6px; padding: 2px 3px 2px 8px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); }
    .rm-conn-name { flex: 1; min-width: 0; padding: 0; border: 0; background: transparent; color: var(--rm-ink); text-align: left; overflow-wrap: anywhere; cursor: pointer; }
    .rm-x { display: inline-grid; place-items: center; flex: none; width: 20px; height: 20px; padding: 0; border: 0; border-radius: 3px; background: transparent; color: var(--rm-muted); cursor: pointer; }
    .rm-x:hover { background: var(--rm-hover); color: var(--rm-ink); }
    .rm-x svg { width: 11px; height: 11px; }
    .rm-modal { position: absolute; inset: 0; z-index: 50; display: flex; align-items: center; justify-content: center; padding: 16px; background: rgba(0, 0, 0, 0.45); }
    .rm-dialog { width: 100%; max-width: 440px; max-height: 90%; overflow: auto; border: 1px solid var(--rm-line); border-radius: 8px; background: var(--rm-bar); color: var(--rm-ink); box-shadow: var(--shadow-lg); }
    .rm-dialog h2 { margin: 0; padding: 14px 18px 0; font-size: 1.15em; font-weight: 600; }
    .rm-dialog-body { display: flex; flex-direction: column; gap: 10px; padding: 10px 18px; }
    .rm-dialog-body p { margin: 0; overflow-wrap: anywhere; }
    .rm-dialog label { display: flex; flex-direction: column; gap: 4px; color: var(--rm-muted); font-size: .95em; }
    .rm-dialog input, .rm-dialog textarea, .rm-dialog select { width: 100%; min-height: 28px; padding: 4px 8px; border: 1px solid var(--rm-line); border-radius: 4px; background: var(--rm-field); outline: none; }
    .rm-dialog textarea { min-height: 84px; line-height: 1.5; resize: vertical; }
    .rm-dialog input:focus, .rm-dialog textarea:focus, .rm-dialog select:focus { border-color: var(--rm-focus); }
    .rm-dialog-actions { display: flex; justify-content: flex-end; gap: 8px; padding: 6px 18px 14px; }
    .rm-btn { min-height: 26px; padding: 3px 14px; border: 1px solid var(--rm-line); border-radius: 4px; background: transparent; color: var(--rm-ink); cursor: pointer; }
    .rm-btn:hover { background: var(--rm-hover); }
    .rm-btn.primary { border-color: var(--rm-primary); background: var(--rm-primary); color: var(--on-rm-primary); }
    .rm-btn.primary:hover { background: var(--rm-primary-hover); }
    .rm-btn.danger { border-color: var(--rm-danger); background: var(--rm-danger); color: var(--on-rm-danger); }
    .rm-toast { position: absolute; left: 50%; bottom: 40px; z-index: 60; transform: translateX(-50%); max-width: 70%; padding: 6px 12px; border: 1px solid var(--rm-line); border-radius: 6px; background: var(--rm-chip); color: var(--rm-ink); box-shadow: var(--rm-pop); pointer-events: none; }
    .rm-toast[hidden] { display: none; }
    .rm-problem { display: none; align-items: center; gap: 10px; padding: 4px 12px; background: var(--rm-warn-bg, rgba(206, 145, 120, 0.16)); color: var(--rm-warn-fg, var(--accent-warning)); font-size: calc(12px * var(--ui-scale, 1)); border-bottom: 1px solid var(--border-color); }
    .rm-problem.visible { display: flex; }
    .rm-problem span { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .rm-problem button { border: 0; background: transparent; color: inherit; cursor: pointer; font-size: 14px; }
    @media (max-width: 760px) {
        .rm-workspace { flex-direction: column; }
        .rm-left { flex: none; height: 58vh; min-height: 300px; }
        .rm-divider { display: none; }
        .rm-panel { width: 100%; max-width: none; min-width: 0; min-height: 240px; border-top: 1px solid var(--rm-line); }
    }
    `;
    const styleEl = document.createElement('style');
    styleEl.id = 'research-map-style';
    styleEl.textContent = css;
    document.head.appendChild(styleEl);
})(/** @type {any} */ (window).MVResearchMapView);
