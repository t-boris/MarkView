// Research map: selection, the properties panel, the node menu, AI actions, export and the dialogs.
(function (A) {
    'use strict';
    if (!A.ready) return;   // the page has no editor area, or no layout engine (the first part returned early): nothing to set up
    const {
        AI_ACTIONS, LIMITS, Layout, NODE_ICONS, PANEL_BOX, SHAPE_IDS, SHAPE_NAMES, SIZE_PRESETS, VISUAL_KINDS, boxOf,
        branchHex, clamp, clearLink, closeQueries, diagramSourceOf, el, ensureVisible, fillVisual, fitTitle, flushAll,
        focusNode, h, icon, imageOf, imageURL, nodeById, queueUpdate, reveal, rm, saveSoon, send, setGlyph, toast, visualOf
    } = A;
    Object.assign(A, {
        aiBusy, closeExport, closeMenu, currentDescription, fillPanel, openMenu, renderAI, runAI, select, syncSelection,
        toggleDrawList, toggleExport
    });

    // ---- selection and panel ---------------------------------------------------------------------------------------------------
    function select(id) {
        if (id) clearLink();
        if (rm.selected === id) return;
        flushAll();
        closeMenu();
        rm.selected = id;
        syncSelection();
        fillPanel();
        saveSoon();
    }
    function syncSelection() {
        rm.els.forEach(function (entry, id) {
            const chosen = id === rm.selected;
            entry.btn.setAttribute('aria-pressed', chosen ? 'true' : 'false');
            entry.wrap.classList.toggle('selected', chosen);
            entry.handles.forEach(function (handle) { handle.hidden = !chosen; });
        });
    }

    /** The description as the page now holds it: an edit not sent yet wins over the snapshot. */
    function currentDescription(id) {
        const pending = rm.pending[id];
        if (pending && Object.prototype.hasOwnProperty.call(pending.fields, 'description')) return pending.fields.description;
        const node = nodeById(id);
        return node ? node.description : '';
    }
    function syncVisualPanel(node) {
        const kind = node.visual || 'text';
        VISUAL_KINDS.forEach(function (k) { el.visualBtns[k[0]].setAttribute('aria-pressed', k[0] === kind ? 'true' : 'false'); });
        el.visualPane.hidden = !node.visual;
        const v = visualOf(node);
        el.shapeRow.hidden = !!v;
        if (!node.visual) { el.visualPreview._vk = ''; return; }
        const diagram = node.visual === 'diagram';
        el.visualSource.hidden = !diagram;
        el.imageInput.hidden = diagram;
        if (diagram) setField(el.visualSource, diagramSourceOf(node.description) || '', node.id, 'description');
        else setField(el.imageInput, (imageOf(node.description) || {}).src || '', node.id, 'description');
        el.visualPreview.hidden = !v;
        el.visualExpand.hidden = !v;
        if (v) fillVisual(el.visualPreview, v, PANEL_BOX, node.title, null);
        else el.visualPreview._vk = '';
    }

    function setField(field, value, id, key) {
        if (field.value === value) return;
        // Never overwrite what the person is typing, or an edit that has not been sent yet.
        if (document.activeElement === field) return;
        if (rm.pending[id] && Object.prototype.hasOwnProperty.call(rm.pending[id].fields, key)) return;
        field.value = value;
    }
    /** The fields a person types in: a node shown anew takes its values, the same node keeps an edit in progress. */
    function fillTextFields(node, fresh) {
        if (fresh) {
            el.titleInput.value = node.title;
            el.titleError.textContent = '';
            el.desc.value = node.description;
            el.tagInput.value = '';
        } else {
            if (!el.titleError.textContent) setField(el.titleInput, node.title, node.id, 'title');
            setField(el.desc, node.description, node.id, 'description');
        }
    }
    function iconName(value) {
        if (!value) return 'None';
        return NODE_ICONS[value] ? value.charAt(0).toUpperCase() + value.slice(1) : 'Emoji';
    }
    /** Colour, icon, picture and number badge. */
    function fillBadges(node, forceNumber) {
        const shownColor = node.color || branchHex(node.id);
        if (document.activeElement !== el.color) el.color.value = shownColor;
        el.colorClear.hidden = !node.color;
        setGlyph(el.iconGlyph, node.icon);
        el.iconText.textContent = iconName(node.icon);
        el.iconClear.hidden = !node.icon;
        const pictureURL = node.image ? imageURL(node.image) : null;
        el.imageThumb.hidden = !pictureURL;
        if (pictureURL && el.imageThumb._key !== pictureURL) { el.imageThumb._key = pictureURL; el.imageThumb.src = pictureURL; }
        el.imageText.textContent = node.image ? node.image.split('/').pop().slice(0, 28) : 'None';
        el.imageClear.hidden = !node.image;
        if (forceNumber === true || document.activeElement !== el.numberInput) el.numberInput.value = node.number == null ? '' : String(node.number);
    }
    function fillShapeButton(id, shown) {
        const name = (rm.snap.shapeNames && rm.snap.shapeNames[id]) || SHAPE_NAMES[id];
        const button = el.shapeBtns[id];
        button.setAttribute('aria-pressed', id === shown ? 'true' : 'false');
        button.title = name;
        button.setAttribute('aria-label', name + ' shape');
    }
    function fillSizeInput(key, input, look, forceNumber) {
        input.min = String(LIMITS[key][0]);
        input.max = String(LIMITS[key][1]);
        if (forceNumber === true || document.activeElement !== input) input.value = look[key] == null ? '' : String(look[key]);
    }
    /** Shape and size: the buttons say what is set; the fields show the stored values (empty is automatic). */
    function fillLook(node, forceNumber) {
        const look = boxOf(node), shown = node.shape || 'rounded';
        SHAPE_IDS.forEach(function (id) { fillShapeButton(id, shown); });
        el.sizeBtns.auto.setAttribute('aria-pressed', look.width == null && look.height == null ? 'true' : 'false');
        SIZE_PRESETS.forEach(function (p) { el.sizeBtns[p.id].setAttribute('aria-pressed', look.width === p.w && look.height === p.h ? 'true' : 'false'); });
        fillSizeInput('width', el.widthInput, look, forceNumber);
        fillSizeInput('height', el.heightInput, look, forceNumber);
    }
    function tagChip(node, tag) {
        const drop = function () {
            queueUpdate(node.id, { tags: node.tags.filter(function (t) { return t !== tag; }) }, true);
        };
        return h('span', { class: 'rm-tag', 'data-tag': tag }, tag, h('button', { type: 'button', 'aria-label': 'Remove tag “' + tag + '”', onClick: drop }, '×'));
    }
    /** Chips before the input, which keeps its focus and caret. */
    function fillTags(node) {
        Array.prototype.slice.call(el.tags.querySelectorAll('.rm-tag')).forEach(function (chip) { chip.remove(); });
        node.tags.forEach(function (tag) { el.tags.insertBefore(tagChip(node, tag), el.tagInput); });
    }
    function sourceButton(source) {
        return h('button', { class: 'rm-ev-source', type: 'button', title: 'Open ' + source, 'data-source': source, onClick: function (event) {
            event.preventDefault();
            event.stopPropagation();
            send('open', { source: source });
        } }, source);
    }
    function evidenceRow(ev) {
        const row = h('li', { class: 'rm-ev-row' },
            h('span', { class: 'rm-ev-chip', 'data-label': ev.label }, ev.label || 'Finding'),
            h('span', { class: 'rm-ev-text' }, ev.text));
        if (ev.source) row.appendChild(sourceButton(ev.source));
        return row;
    }
    function fillEvidence(node) {
        el.evList.textContent = '';
        node.evidence.forEach(function (ev) { el.evList.appendChild(evidenceRow(ev)); });
    }
    function connectionRow(node, l) {
        const otherId = l.from === node.id ? l.to : l.from, other = nodeById(otherId);
        const name = other ? other.title : otherId;
        return h('li', { class: 'rm-conn-row', 'data-from': l.from, 'data-to': l.to },
            h('button', { class: 'rm-conn-name', type: 'button', title: 'Select this node', onClick: function () { reveal(otherId); select(otherId); ensureVisible(otherId); } }, '↔ ' + name),
            h('button', { class: 'rm-x', type: 'button', title: 'Remove this connection', 'aria-label': 'Remove the connection to “' + name + '”', onClick: function () { send('unlink', { from: l.from, to: l.to }); } }, icon('close')));
    }
    /** Logical connections of this node, each removable. */
    function fillConnections(node) {
        el.connList.textContent = '';
        const mine = rm.snap.links.filter(function (l) { return l.from === node.id || l.to === node.id; });
        mine.forEach(function (l) { el.connList.appendChild(connectionRow(node, l)); });
        el.connHeading.textContent = 'Connections (' + mine.length + ')';
        el.connSection.hidden = mine.length === 0;
    }
    function fillPanel(forceNumber) {
        const node = nodeById(rm.selected);
        el.empty.hidden = !!node;
        el.body.hidden = !node;
        if (!node) { rm.panelFor = null; return; }
        const fresh = rm.panelFor !== node.id;
        rm.panelFor = node.id;
        fillTextFields(node, fresh);
        syncVisualPanel(node);
        fillBadges(node, forceNumber);
        fillLook(node, forceNumber);
        fillTags(node);
        fillEvidence(node);
        renderAI();
        el.evHeading.textContent = 'Evidence (' + node.evidence.length + ')';
        el.evSection.hidden = node.evidence.length === 0;
        fillConnections(node);
        // Last, when the panel has its final content: a scrollbar that appears now narrows the title field. The second pass
        // measures at the final width (a taller title can itself bring the scrollbar).
        fitTitle();
        fitTitle();
    }

    // ---- node menu -----------------------------------------------------------------------------------------------------------------
    function closeMenu() {
        if (rm.menu == null && !rm.menuEl) return;
        const entry = rm.els.get(rm.menu);
        if (entry) {
            entry.wrap.classList.remove('menu-open');
            entry.tri.setAttribute('aria-expanded', 'false');
        }
        if (rm.menuEl) { rm.menuEl.remove(); rm.menuEl = null; }
        rm.menu = null;
    }
    /** Under the node's menu button, at screen size (the menu is not part of the zoomed map), kept inside the map area. */
    function placeMenu(bar, entry) {
        const host = el.left.getBoundingClientRect(), anchor = entry.tri.getBoundingClientRect();
        const width = bar.offsetWidth, height = bar.offsetHeight;
        let left = anchor.right - host.left - width, top = anchor.bottom - host.top + 4;
        left = clamp(left, 4, Math.max(4, host.width - width - 4));
        if (top + height > host.height - 4) top = Math.max(4, host.height - height - 4);
        bar.style.left = left + 'px';
        bar.style.top = top + 'px';
    }
    function aiBusy() { return !!(rm.snap && (rm.snap.job || rm.snap.status === 'researching')); }
    const BUSY_HINT = 'An AI job is already working on this map; stop it or wait for it first.';
    A.BUSY_HINT = BUSY_HINT;
    /** One entry of the node menu: Arrange and Draw open a list inside the menu, every other entry closes it and runs. */
    function menuItem(menu, item) {
        const bar = menu.bar;
        const button = h('button', { class: 'rm-item' + (item.ai ? ' ai' : '') + (item.danger ? ' danger' : ''), type: 'button', role: 'menuitem', 'data-act': item.act,
            title: item.off && item.offHint ? item.offHint : (item.hint || item.label), 'aria-label': item.label, disabled: !!item.off }, icon(item.icon), h('span', null, item.label));
        if (item.more) button.appendChild(h('span', { class: 'rm-more', 'aria-hidden': 'true' }, '▾'));
        button.addEventListener('click', function (event) {
            event.stopPropagation();
            if (item.act === 'arrange') { toggleLayouts(bar, menu.node, button, menu.entry); return; }
            if (item.act === 'draw') { toggleDrawMenu(bar, menu.node, button, menu.entry); return; }
            closeMenu();
            item.run();
        });
        bar.appendChild(button);
    }
    function menuSeparator(bar) { bar.appendChild(h('div', { class: 'rm-sep', role: 'separator' })); }
    function addAIItems(menu) {
        const node = menu.node, busy = aiBusy();
        const dialogs = { develop: true, correct: true };
        AI_ACTIONS.forEach(function (action) {
            menuItem(menu, { act: action.act, label: action.label + (dialogs[action.act] ? '…' : ''), icon: action.icon, ai: true, hint: action.hint, off: busy, offHint: BUSY_HINT,
                run: function () { runAI(action.act, node); } });
        });
        menuItem(menu, { act: 'draw', label: 'Draw', icon: 'diagram', ai: true, more: true, hint: 'The AI draws a diagram of this node as a child node: sequence, flowchart, data flow and more',
            off: busy, offHint: BUSY_HINT, run: null });
    }
    function addEditItems(menu) {
        const node = menu.node, id = node.id;
        menuItem(menu, { act: 'add', label: 'Add child node…', icon: 'plus', run: function () { A.addChildDialog(node); } });
        menuItem(menu, { act: 'link', label: 'Add logical connection…', icon: 'link', off: rm.snap.nodes.length < 2, run: function () { A.linkDialog(node); } });
        menuItem(menu, { act: 'edit', label: 'Edit title…', icon: 'edit', run: function () { A.editDialog(node); } });
        menuItem(menu, { act: 'icon', label: 'Icon…', icon: 'tag', hint: 'Choose an icon or an emoji for this node', run: function () { select(id); A.iconDialog(node); } });
        menuItem(menu, { act: 'image', label: 'Image…', icon: 'photo', hint: 'Add a picture to this node, shown beside its icon', run: function () { select(id); A.pictureDialog(node); } });
    }
    function addBranchItems(menu) {
        const id = menu.node.id;
        const kids = rm.snap.nodes.filter(function (n) { return n.parent === id; });
        const numbered = kids.length > 0 && kids.every(function (n, i) { return n.number === i + 1; });
        menuItem(menu, { act: 'number-children', label: numbered ? 'Remove numbers from children' : 'Number children 1, 2, 3…', icon: 'text',
            hint: numbered ? 'Take the number badges off the child nodes' : 'Give the child nodes the number badges 1, 2, 3 in map order',
            off: kids.length === 0, offHint: 'This node has no children', run: function () { send('numberChildren', { id: id, clear: numbered }); } });
        menuItem(menu, { act: 'focus', label: 'Focus on this node', icon: 'centre', hint: 'Fold everything except the path from the root to this node and its children',
            run: function () { focusNode(id); } });
        menuItem(menu, { act: 'arrange', label: 'Arrange branch', icon: 'grid', more: true, hint: 'Choose how this branch lays out its nodes', run: null });
    }
    function openMenu(id) {
        closeMenu();
        closeExport();
        const entry = rm.els.get(id), node = nodeById(id);
        if (!entry || !node) return;
        const isRoot = id === rm.snap.nodes[0].id;
        const bar = h('div', { class: 'rm-actions', role: 'menu', 'aria-label': 'Actions for node “' + node.title + '”' });
        const menu = { bar: bar, node: node, entry: entry };
        addAIItems(menu);
        menuSeparator(bar);
        addEditItems(menu);
        addBranchItems(menu);
        menuSeparator(bar);
        menuItem(menu, { act: 'delete', label: 'Delete node…', icon: 'trash', danger: true, off: isRoot, offHint: 'The root node cannot be deleted', run: function () { A.deleteDialog(node); } });
        el.left.appendChild(bar);
        placeMenu(bar, entry);
        entry.wrap.classList.add('menu-open');
        entry.tri.setAttribute('aria-expanded', 'true');
        rm.menu = id;
        rm.menuEl = bar;
    }
    function toggleLayouts(bar, node, anchorButton, entry) {
        const existing = bar.querySelector('.rm-layouts');
        if (existing) { existing.remove(); placeMenu(bar, entry); return; }
        const layouts = rm.snap.layouts.length ? rm.snap.layouts : Layout.PRESETS.map(function (id) { return { id: id, name: id.charAt(0).toUpperCase() + id.slice(1) }; });
        const current = Layout.effectiveLayout(rm.snap.nodes, node.id, rm.snap.layouts);
        const list = h('div', { class: 'rm-layouts', role: 'menu', 'aria-label': 'Arrange branch' });
        layouts.forEach(function (layout) {
            const on = layout.id === current;
            const button = h('button', { type: 'button', role: 'menuitemradio', 'aria-checked': on ? 'true' : 'false', 'data-layout': layout.id }, h('span', { class: 'rm-check' }, on ? '✓' : ''), layout.name);
            button.addEventListener('click', function (event) {
                event.stopPropagation();
                closeMenu();
                send('layout', { id: node.id, layout: layout.id });
            });
            list.appendChild(button);
        });
        anchorButton.insertAdjacentElement('afterend', list);
        placeMenu(bar, entry);
    }

    // ---- Draw: a diagram of a node as a child node (REQ-012, DEC-013) -------------------------------------------------------------
    function drawKinds() { return (rm.snap && rm.snap.drawKinds) || []; }
    function drawButtons(node, after) {
        return drawKinds().map(function (kind) {
            const button = h('button', { type: 'button', role: 'menuitem', 'data-kind': kind.id, title: kind.hint || kind.name }, kind.name + (kind.id === 'custom' ? '…' : ''));
            button.addEventListener('click', function (event) {
                event.stopPropagation();
                after();
                runDraw(node, kind);
            });
            return button;
        });
    }
    function toggleDrawMenu(bar, node, anchorButton, entry) {
        const existing = bar.querySelector('.rm-draw-menu');
        if (existing) { existing.remove(); placeMenu(bar, entry); return; }
        const list = h('div', { class: 'rm-layouts rm-draw-menu', role: 'menu', 'aria-label': 'Diagram types' }, drawButtons(node, closeMenu));
        anchorButton.insertAdjacentElement('afterend', list);
        placeMenu(bar, entry);
    }
    function toggleDrawList() {
        const node = nodeById(rm.selected);
        if (!node) return;
        const open = el.drawList.hidden;
        el.drawList.textContent = '';
        if (open) drawButtons(node, function () { toggleDrawList(); }).forEach(function (b) { el.drawList.appendChild(b); });
        el.drawList.hidden = !open;
        el.drawBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
    }
    function runDraw(node, kind) {
        if (aiBusy()) { toast(BUSY_HINT); return; }
        if (kind.id === 'custom') { A.drawDialog(node); return; }
        send('draw', { id: node.id, kind: kind.id });
    }

    // ---- AI actions on a node (REQ-006) ----------------------------------------------------------------------------------------------
    function runAI(act, node) {
        if (!node) return;
        if (aiBusy()) { toast(BUSY_HINT); return; }
        if (act === 'describe') send('describe', { id: node.id });
        else if (act === 'investigate') send('investigate', { id: node.id });
        else if (act === 'develop') A.developDialog(node);
        else if (act === 'correct') A.correctDialog(node);
    }
    function renderAI() {
        const busy = aiBusy();
        el.aiButtons.forEach(function (button) { button.disabled = busy; });
        if (busy && !el.drawList.hidden) toggleDrawList();
        el.aiNote.textContent = busy ? BUSY_HINT : '';
    }

    // ---- export menu -----------------------------------------------------------------------------------------------------------------
    function toggleExport() {
        if (rm.exportOpen) { closeExport(); return; }
        closeMenu();
        closeQueries();
        rm.exportOpen = true;
        el.exportMenu.hidden = false;
        el.exportBtn.setAttribute('aria-expanded', 'true');
    }
    function closeExport() {
        rm.exportOpen = false;
        el.exportMenu.hidden = true;
        el.exportBtn.setAttribute('aria-expanded', 'false');
    }
})(window.MVResearchMapView);
