// Research map: the stylesheet, the toolbar and the map's elements, and the properties panel (built once, filled per node).
(function (A) {
    'use strict';
    if (!A.ready) return;   // the page has no editor area, or no layout engine (the first part returned early): nothing to set up
    const {
        AI_ACTIONS, LIMITS, MAX_NUMBER, MAX_TITLE, NS, PANEL_DEFAULT, PANEL_MAX, PANEL_MIN, SHAPE_IDS, SHAPE_PATHS,
        SIZE_PRESETS, VISUAL_KINDS, flushUpdate, h, host, icon, imageOf, queueUpdate, rm, withDiagram, withImage
    } = A;
    Object.assign(A, { fitTitle, modeSwitch });

    // ---- the page structure ---------------------------------------------------------------------------------------------
    const el = {};
    A.el = el;
    function tool(act, label, content, handler) {
        return h('button', { class: 'rm-tool', type: 'button', 'data-act': act, title: label, 'aria-label': label, onClick: handler }, content);
    }
    const VIEWS = [['map', 'Map', 'The mind map'], ['view', 'View', 'The file as ordinary Markdown'], ['source', 'Source', 'The Markdown source']];
    /** One Map | View | Source switch; there are two of them (map toolbar, top bar) and both follow the current view. */
    function modeSwitch() {
        return h('div', { class: 'mv-modes', role: 'group', 'aria-label': 'View of this map' }, VIEWS.map(function (v) {
            return h('button', { type: 'button', 'data-view': v[0], 'aria-pressed': 'false', title: v[2], onClick: function () { A.showView(v[0]); } }, v[1]);
        }));
    }
    el.modes = modeSwitch();
    el.title = h('strong');
    el.question = h('span');
    el.status = h('div', { class: 'rm-status', hidden: true, 'aria-live': 'polite' });
    el.queryCount = h('span', { class: 'rm-count' });
    el.queriesBtn = tool('queries', 'Web searches the research ran', [icon('search'), el.queryCount], function (e) { e.stopPropagation(); A.toggleQueries(); });
    el.queriesBtn.hidden = true;
    el.zoom = h('span', { class: 'rm-zoom', 'aria-live': 'polite' });
    el.popover = h('div', { class: 'rm-popover', hidden: true, role: 'dialog', 'aria-label': 'Web searches' });
    function tbtn(act, label, title, handler, extra) {
        return h('button', { class: 'rm-tbtn', type: 'button', 'data-act': act, title: title, onClick: handler }, extra || null, label);
    }
    el.exportBtn = tbtn('export', 'Export', 'Export the map as a Markdown report or a PDF', function (e) { e.stopPropagation(); A.toggleExport(); }, icon('download'));
    el.exportBtn.setAttribute('aria-haspopup', 'true');
    el.exportBtn.setAttribute('aria-expanded', 'false');
    el.exportBtn.appendChild(icon('chevron'));
    el.exportMenu = h('div', { class: 'rm-exportmenu', role: 'menu', 'aria-label': 'Export', hidden: true },
        h('button', { class: 'rm-item', type: 'button', role: 'menuitem', 'data-act': 'export-markdown', title: 'The AI writes a report of the whole map as a document you can share, saved as Markdown', onClick: function (e) { e.stopPropagation(); A.closeExport(); A.exportDialog('markdown'); } }, icon('text'), h('span', null, 'Markdown report…')),
        h('button', { class: 'rm-item', type: 'button', role: 'menuitem', 'data-act': 'export-pdf', title: 'The same report as a PDF', onClick: function (e) { e.stopPropagation(); A.closeExport(); A.exportDialog('pdf'); } }, icon('download'), h('span', null, 'PDF…')),
        h('div', { class: 'rm-sep', role: 'separator' }),
        h('button', { class: 'rm-item', type: 'button', role: 'menuitem', 'data-act': 'translate', title: 'The AI translates this map into another language', onClick: function (e) { e.stopPropagation(); A.closeExport(); A.translateDialog(); } }, icon('text'), h('span', null, 'Translate map…')));
    el.collapseBtn = tbtn('collapse-all', 'Collapse all', 'Fold every branch so that only the root and its main branches show', function () { A.collapseAll(); });
    el.expandBtn = tbtn('expand-all', 'Expand all', 'Show every node', function () { A.expandAll(); });
    el.toolbar = h('div', { class: 'rm-toolbar' },
        el.modes,
        h('div', { class: 'rm-heading' }, el.title, el.question),
        el.status,
        el.queriesBtn,
        el.collapseBtn,
        el.expandBtn,
        el.exportBtn,
        h('span', { class: 'rm-tsep', 'aria-hidden': 'true' }),
        tool('zoom-out', 'Zoom out', icon('minus'), function () { A.zoomAtCentre(rm.view.scale / 1.2); }),
        el.zoom,
        tool('zoom-in', 'Zoom in', icon('plus'), function () { A.zoomAtCentre(rm.view.scale * 1.2); }),
        tool('centre', 'Centre the map on the root node at 100%', icon('centre'), function () { A.centreView(); }),
        el.popover,
        el.exportMenu);

    el.svg = document.createElementNS(NS, 'svg');
    el.svg.setAttribute('class', 'rm-lines');
    el.svg.setAttribute('aria-hidden', 'true');
    el.world = h('div', { class: 'rm-world' }, el.svg);
    el.loading = h('div', { class: 'rm-loading' }, 'Loading the research map…');
    el.viewport = h('div', { class: 'rm-viewport', tabindex: '0', role: 'region', 'aria-label': 'Research map. Drag the background to move the map and drag nodes to change their positions.' }, el.world, el.loading);
    el.hint = h('div', { class: 'rm-hint' }, 'Drag the map and nodes · the mouse wheel zooms');
    el.readout = h('div', { class: 'rm-readout', hidden: true });
    el.left = h('section', { class: 'rm-left', 'aria-label': 'Research map' }, el.viewport, el.hint, el.readout);

    el.divider = h('div', { class: 'rm-divider', role: 'separator', tabindex: '0', 'aria-label': 'Resize properties panel', 'aria-orientation': 'vertical', 'aria-valuemin': String(PANEL_MIN), 'aria-valuemax': String(PANEL_MAX) });
    el.panel = h('aside', { class: 'rm-panel', 'aria-label': 'Node properties' });
    el.workspace = h('div', { class: 'rm-workspace' }, el.left, el.divider, el.panel);
    el.toast = h('div', { class: 'rm-toast', hidden: true, role: 'status' });
    el.root = h('div', { class: 'rm-root', id: 'research-map-container' }, el.toolbar, el.workspace, el.toast);
    host.appendChild(el.root);

    // A one-line notice outside the map: shown above the editor when the file cannot be shown as a map.
    el.problemText = h('span');
    el.problem = h('div', { class: 'rm-problem', id: 'research-map-problem', role: 'alert' }, el.problemText, h('button', { type: 'button', 'aria-label': 'Dismiss', onClick: function () { A.hideProblem(); } }, '✕'));
    if (host.parentNode) host.parentNode.insertBefore(el.problem, host);

    // ---- the properties panel (built once, filled per node) ---------------------------------------------------------------
    function buildNameFields() {
        el.empty = h('p', { class: 'rm-empty' }, 'Select a node on the map');
        el.titleInput = h('textarea', { class: 'rm-title-input', rows: '1', maxlength: String(MAX_TITLE), 'aria-label': 'Node name', spellcheck: 'false' });
        el.titleError = h('p', { class: 'rm-error', role: 'alert' });
        el.tagInput = h('input', { class: 'rm-tag-input', maxlength: String(MAX_TITLE), placeholder: 'Add tag', 'aria-label': 'Add tag' });
        el.tags = h('div', { class: 'rm-tags' }, el.tagInput);
    }
    /** Colour, icon, picture and number badge of the node. */
    function buildBadgeControls() {
        el.color = h('input', { class: 'rm-color-input', type: 'color', 'aria-label': 'Node color', title: 'Node color' });
        el.colorClear = h('button', { class: 'rm-x', type: 'button', title: 'Use the branch colour', 'aria-label': 'Use the branch colour' }, icon('close'));
        el.iconPick = h('button', { class: 'rm-icon-pick', type: 'button', 'data-act': 'icon', title: 'Choose an icon for this node', onClick: function () { A.iconDialog(A.nodeById(rm.selected)); } });
        el.iconGlyph = h('span', { class: 'rm-glyph', 'aria-hidden': 'true' });
        el.iconText = h('span', null, 'None');
        el.iconPick.appendChild(el.iconGlyph);
        el.iconPick.appendChild(el.iconText);
        el.iconClear = h('button', { class: 'rm-x', type: 'button', 'data-act': 'icon-clear', title: 'Remove the icon', 'aria-label': 'Remove the icon' }, icon('close'));
        el.imageThumb = h('img', { class: 'rm-picture-thumb', alt: '', hidden: true });
        el.imageText = h('span', null, 'None');
        el.imagePick = h('button', { class: 'rm-picture-pick', type: 'button', 'data-act': 'image', title: 'Choose a picture for this node, shown beside its icon', onClick: function () { A.pictureDialog(A.nodeById(rm.selected)); } }, el.imageThumb, el.imageText);
        el.imageClear = h('button', { class: 'rm-x', type: 'button', 'data-act': 'image-clear', title: 'Remove the picture', 'aria-label': 'Remove the picture' }, icon('close'));
        el.numberInput = h('input', { class: 'rm-number-input', type: 'number', min: '1', max: String(MAX_NUMBER), step: '1', inputmode: 'numeric', 'aria-label': 'Number badge', title: 'A number shown before the title (1 to ' + MAX_NUMBER + '); leave it empty for none', placeholder: '—' });
    }
    function shapeButton(id) {
        return h('button', { type: 'button', 'data-shape': id, 'aria-pressed': 'false', onClick: function () {
            if (rm.selected) queueUpdate(rm.selected, { shape: id === 'rounded' ? '' : id }, true);
        } }, icon(id, SHAPE_PATHS));
    }
    function sizeButton(id, label, title, patch) {
        el.sizeBtns[id] = h('button', { type: 'button', 'data-size': id, 'aria-pressed': 'false', title: title, onClick: function () {
            if (rm.selected) queueUpdate(rm.selected, patch, true);
        } }, label);
        return el.sizeBtns[id];
    }
    /** Shape and size of the node (REQ-009): a shape picker, Auto/S/M/L and the exact width and height. */
    function buildLookControls() {
        el.shapeBtns = {};
        SHAPE_IDS.forEach(function (id) { el.shapeBtns[id] = shapeButton(id); });
        el.shapeSeg = h('div', { class: 'rm-seg', role: 'group', 'aria-label': 'Node shape' }, SHAPE_IDS.map(function (id) { return el.shapeBtns[id]; }));
        el.sizeBtns = {};
        el.sizeSeg = h('div', { class: 'rm-seg', role: 'group', 'aria-label': 'Node size' },
            sizeButton('auto', 'Auto', 'Fit the size to the title', { width: null, height: null }),
            SIZE_PRESETS.map(function (p) { return sizeButton(p.id, p.label, 'Width ' + p.w + ', height ' + p.h, { width: p.w, height: p.h }); }));
        el.widthInput = h('input', { type: 'number', step: '1', inputmode: 'numeric', 'data-dim': 'width', 'aria-label': 'Node width', placeholder: 'Auto' });
        el.heightInput = h('input', { type: 'number', step: '1', inputmode: 'numeric', 'data-dim': 'height', 'aria-label': 'Node height', placeholder: 'Auto' });
        el.shapeRow = h('div', { class: 'rm-look-row' }, h('span', null, 'Shape'), el.shapeSeg);
    }
    function visualButton(kind) {
        return h('button', { type: 'button', 'data-visual': kind[0], 'aria-pressed': 'false', onClick: function () {
            if (rm.selected) queueUpdate(rm.selected, { visual: kind[0] === 'text' ? '' : kind[0] }, true);
        } }, kind[1]);
    }
    /** What the node shows: its title (Text), the first Mermaid block of the description (Diagram) or its first picture (Image). */
    function buildVisualControls() {
        el.visualBtns = {};
        VISUAL_KINDS.forEach(function (kind) { el.visualBtns[kind[0]] = visualButton(kind); });
        el.visualSeg = h('div', { class: 'rm-seg', role: 'group', 'aria-label': 'What the node shows' }, VISUAL_KINDS.map(function (kind) { return el.visualBtns[kind[0]]; }));
        el.visualPreview = h('div', { class: 'rm-vis rm-vis-panel' });
        el.visualExpand = h('button', { class: 'rm-chip-btn', type: 'button', title: 'Open full screen: wheel to zoom, drag to move, Esc to close', onClick: function () { A.expandVisual(rm.selected); } }, icon('open'), 'Expand');
        el.visualSource = h('textarea', { class: 'rm-vis-source', 'aria-label': 'Mermaid source', placeholder: 'Paste or type Mermaid, for example: sequenceDiagram', spellcheck: 'false' });
        el.imageInput = h('input', { type: 'text', class: 'rm-image-input', 'aria-label': 'Image address or project path', placeholder: 'images/screen.png or https://…', spellcheck: 'false' });
        el.visualPane = h('div', { class: 'rm-visual-pane', hidden: true }, el.visualPreview, el.visualExpand, el.visualSource, el.imageInput);
    }
    function buildDescriptionControls() {
        el.desc = h('textarea', { class: 'rm-desc', 'aria-label': 'Markdown description', placeholder: 'Add a Markdown description' });
        const fmt = function (label, text, before, after, placeholder) {
            return h('button', { class: 'rm-icon', type: 'button', title: label, 'aria-label': label, 'data-fmt': label.toLowerCase(), onClick: function () { insertMarkdown(before, after, placeholder); } }, text);
        };
        el.format = h('div', { class: 'rm-format', 'aria-label': 'Markdown formatting', role: 'group' },
            fmt('Bold', 'B', '**', '**', 'text'), fmt('Italic', 'I', '*', '*', 'text'), fmt('Link', '↗', '[', '](url)', 'text'),
            fmt('Image', '▧', '![', '](image url)', 'description'), fmt('List', '☷', '- ', '', 'item'));
    }
    function buildRelationLists() {
        el.evHeading = h('h3', null, 'Evidence');
        el.evList = h('ul', { class: 'rm-list' });
        el.evSection = h('div', { class: 'rm-section', hidden: true }, el.evHeading, el.evList);
        el.connHeading = h('h3', null, 'Connections');
        el.connList = h('ul', { class: 'rm-list' });
        el.connSection = h('div', { class: 'rm-section', hidden: true }, el.connHeading, el.connList);
    }
    function buildAIControls() {
        el.drawBtn = h('button', { class: 'rm-ai-btn', type: 'button', 'data-act': 'draw', 'aria-expanded': 'false', title: 'The AI draws a diagram of this node as a child node', onClick: function () { A.toggleDrawList(); } },
            icon('diagram'), h('span', { class: 'rm-ai-label' }, 'Draw'), h('span', { class: 'rm-more', 'aria-hidden': 'true' }, '▾'));
        el.drawList = h('div', { class: 'rm-draw-list', role: 'menu', 'aria-label': 'Diagram types', hidden: true });
        el.aiButtons = AI_ACTIONS.map(function (action) {
            return h('button', { class: 'rm-ai-btn', type: 'button', 'data-act': action.act, title: action.hint, onClick: function () { A.runAI(action.act, A.nodeById(rm.selected)); } }, icon(action.icon), h('span', { class: 'rm-ai-label' }, action.label));
        });
        el.aiButtons.push(el.drawBtn);
        el.aiNote = h('p', { class: 'rm-ai-note' });
    }
    function assemblePanel() {
        el.body = h('div', { class: 'rm-panel-body', hidden: true },
            el.titleInput, el.titleError,
            h('h3', null, 'AI'), h('div', { class: 'rm-ai', role: 'group', 'aria-label': 'AI actions on this node' }, el.aiButtons), el.drawList, el.aiNote,
            el.tags,
            h('div', { class: 'rm-color-row' }, h('span', null, 'Color'), el.color, el.colorClear),
            h('div', { class: 'rm-badge-row' },
                h('div', { class: 'rm-field' }, h('span', null, 'Icon'), el.iconPick, el.iconClear),
                h('div', { class: 'rm-field' }, h('span', null, 'Number'), el.numberInput)),
            h('div', { class: 'rm-badge-row' }, h('div', { class: 'rm-field' }, h('span', null, 'Picture'), el.imagePick, el.imageClear)),
            el.shapeRow,
            h('div', { class: 'rm-look-row' }, h('span', null, 'Size'), el.sizeSeg),
            h('div', { class: 'rm-look-row' }, h('span', null),
                h('label', { class: 'rm-dim', title: 'Width in pixels; empty is automatic. The title wraps inside it.' }, 'W', el.widthInput),
                h('label', { class: 'rm-dim', title: 'Height in pixels; empty is automatic. The node never gets lower than its title.' }, 'H', el.heightInput)),
            h('div', { class: 'rm-look-row' }, h('span', null, 'Content'), el.visualSeg), el.visualPane,
            h('h3', null, 'Description'), el.format, el.desc,
            el.evSection, el.connSection);
        el.panel.appendChild(el.empty);
        el.panel.appendChild(el.body);
    }

    // ---- what the panel's fields do --------------------------------------------------------------------------------------
    function watchTitleWidth() {
        if (!window.ResizeObserver) return;
        let lastWidth = 0;
        new ResizeObserver(function () {
            const width = el.titleInput.offsetWidth;
            if (width !== lastWidth) { lastWidth = width; fitTitle(); }
        }).observe(el.titleInput);
    }
    function typeTitle() {
        fitTitle();
        const id = rm.selected;
        if (!id) return;
        const value = el.titleInput.value.trim().replace(/\s*\n\s*/g, ' ');
        if (!value) { el.titleError.textContent = 'Enter a node name.'; return; }
        el.titleError.textContent = '';
        queueUpdate(id, { title: value });
        // Only the title text: the badge and the icon of the node card stay.
        const entry = rm.els.get(id);
        if (entry) entry.label.textContent = value;
    }
    function leaveTitle() {
        const id = rm.selected;
        if (!id) return;
        flushUpdate(id);
        const node = A.nodeById(id);
        if (!el.titleInput.value.trim()) { el.titleInput.value = node ? node.title : ''; el.titleError.textContent = ''; }
        else el.titleInput.value = el.titleInput.value.trim();
    }
    function bindTitleInput() {
        el.titleInput.addEventListener('keydown', function (event) {
            // A title is one line: Enter confirms it instead of adding a line.
            if (event.key === 'Enter') { event.preventDefault(); el.titleInput.blur(); }
        });
        el.titleInput.addEventListener('input', typeTitle);
        el.titleInput.addEventListener('blur', leaveTitle);
    }
    function addTag(event) {
        if (event.key !== 'Enter') return;
        event.preventDefault();
        const node = A.nodeById(rm.selected);
        const value = el.tagInput.value.trim().slice(0, MAX_TITLE);
        if (!node || !value) return;
        el.tagInput.value = '';
        if (node.tags.some(function (t) { return t.toLocaleLowerCase() === value.toLocaleLowerCase(); })) return;
        queueUpdate(node.id, { tags: node.tags.concat([value]) }, true);
    }
    function bindBadgeInputs() {
        el.color.addEventListener('input', function () { if (rm.selected) queueUpdate(rm.selected, { color: el.color.value.toLowerCase() }); });
        el.color.addEventListener('change', function () { if (rm.selected) queueUpdate(rm.selected, { color: el.color.value.toLowerCase() }, true); });
        el.colorClear.addEventListener('click', function () { if (rm.selected) queueUpdate(rm.selected, { color: '' }, true); });
        el.iconClear.addEventListener('click', function () { if (rm.selected) queueUpdate(rm.selected, { icon: '' }, true); });
        el.imageClear.addEventListener('click', function () { if (rm.selected) queueUpdate(rm.selected, { image: '' }, true); });
    }
    // The number is confirmed on Enter or when the field is left; an empty field removes it.
    function sendNumber() {
        if (!rm.selected) return;
        const raw = el.numberInput.value.trim();
        const value = raw === '' ? null : Math.floor(Number(raw));
        if (value !== null && !(value >= 1 && value <= MAX_NUMBER)) { A.toast('A number is between 1 and ' + MAX_NUMBER + '.'); A.fillPanel(true); return; }
        const node = A.nodeById(rm.selected);
        if (node && (node.number == null ? null : node.number) === value) return;
        queueUpdate(rm.selected, { number: value }, true);
    }
    // The width and the height are confirmed the same way; an empty field makes that value automatic.
    function sendSize(key, input) {
        if (!rm.selected) return;
        const range = LIMITS[key], raw = input.value.trim();
        const value = raw === '' ? null : Math.round(Number(raw));
        if (value !== null && !(value >= range[0] && value <= range[1])) { A.toast('A ' + key + ' is between ' + range[0] + ' and ' + range[1] + '.'); A.fillPanel(true); return; }
        const node = A.nodeById(rm.selected);
        if (node && A.boxOf(node)[key] === value) return;
        queueUpdate(rm.selected, key === 'width' ? { width: value } : { height: value }, true);
    }
    function bindSizeInput(input) {
        const key = input.getAttribute('data-dim');
        input.addEventListener('change', function () { sendSize(key, input); });
        input.addEventListener('keydown', function (event) { if (event.key === 'Enter') { event.preventDefault(); sendSize(key, input); input.blur(); } });
    }
    function bindMeasureInputs() {
        el.numberInput.addEventListener('change', sendNumber);
        el.numberInput.addEventListener('keydown', function (event) { if (event.key === 'Enter') { event.preventDefault(); sendNumber(); el.numberInput.blur(); } });
        [el.widthInput, el.heightInput].forEach(bindSizeInput);
    }
    function typeImageAddress() {
        const node = A.nodeById(rm.selected);
        if (node) queueUpdate(node.id, { description: withImage(A.currentDescription(node.id), (imageOf(A.currentDescription(node.id)) || {}).alt || node.title, el.imageInput.value) });
    }
    function flushSelected() { if (rm.selected) flushUpdate(rm.selected); }
    function bindContentInputs() {
        el.desc.addEventListener('input', function () { if (rm.selected) queueUpdate(rm.selected, { description: el.desc.value }); });
        el.desc.addEventListener('blur', flushSelected);
        // The Mermaid source and the picture address edit the description's first fence or image (the description stays the one place).
        el.visualSource.addEventListener('input', function () { if (rm.selected) queueUpdate(rm.selected, { description: withDiagram(A.currentDescription(rm.selected), el.visualSource.value) }); });
        el.visualSource.addEventListener('blur', flushSelected);
        el.imageInput.addEventListener('input', typeImageAddress);
        el.imageInput.addEventListener('blur', flushSelected);
    }

    function buildPanel() {
        buildNameFields();
        buildBadgeControls();
        buildLookControls();
        buildDescriptionControls();
        buildVisualControls();
        buildAIControls();
        buildRelationLists();
        assemblePanel();
        watchTitleWidth();
        bindTitleInput();
        el.tagInput.addEventListener('keydown', addTag);
        bindBadgeInputs();
        bindMeasureInputs();
        bindContentInputs();
    }
    /** The title field grows with its text, so a long title is never cut off. */
    function fitTitle() {
        const box = el.titleInput;
        if (!box.offsetParent) return; // the panel is hidden: nothing to measure
        box.style.height = 'auto';
        // scrollHeight leaves out the border, and the box is border-box.
        box.style.height = (box.scrollHeight + box.offsetHeight - box.clientHeight) + 'px';
    }
    function insertMarkdown(before, after, placeholder) {
        const area = el.desc, start = area.selectionStart, end = area.selectionEnd, value = area.value;
        const chosen = value.slice(start, end) || placeholder;
        area.value = value.slice(0, start) + before + chosen + after + value.slice(end);
        area.dispatchEvent(new Event('input', { bubbles: true }));
        area.focus();
        area.setSelectionRange(start + before.length, start + before.length + chosen.length);
    }
    buildPanel();
})(window.MVResearchMapView);
