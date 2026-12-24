// Research map: the dialogs (the web view blocks alert, confirm and prompt, so these are in the page) and the pictures
// dropped onto a node.
(function (A) {
    'use strict';
    if (!A.ready) return;   // the page has no editor area, or no layout engine (the first part returned early): nothing to set up
    const {
        BUSY_HINT, MAX_TITLE, NODE_ICONS, NODE_ICON_IDS, aiBusy, closeMenu, el, h, icon, imageURL, nodeById, queueUpdate,
        rm, select, send, toast
    } = A;
    Object.assign(A, {
        addChildDialog, closeDialog, correctDialog, deleteDialog, developDialog, drawDialog, editDialog, exportDialog,
        iconDialog, linkDialog, pictureDialog, translateDialog
    });

    // ---- the dialog and the text dialog --------------------------------------------------------------------------------------------
    function closeDialog() {
        if (!rm.dialog) return;
        rm.dialog.remove();
        rm.dialog = null;
    }
    function dialogButton(action) {
        return h('button', { class: 'rm-btn' + (action.kind ? ' ' + action.kind : ''), type: 'button', 'data-kind': action.kind || 'ghost', onClick: function () {
            if (action.run && action.run() === false) return;
            closeDialog();
        } }, action.label);
    }
    /** Enter presses the main button from a one-line field, and with Command or Control from a text area. */
    function confirmOnEnter(card, primary) {
        card.addEventListener('keydown', function (event) {
            if (event.key !== 'Enter' || !primary) return;
            const tag = event.target.tagName;
            if (tag === 'INPUT' || ((event.metaKey || event.ctrlKey) && tag === 'TEXTAREA')) { event.preventDefault(); primary.click(); }
        });
    }
    function dialog(title, body, actions, label) {
        closeDialog();
        closeMenu();
        const buttons = actions.map(dialogButton);
        const card = h('div', { class: 'rm-dialog', role: 'dialog', 'aria-modal': 'true', 'aria-label': label || title }, h('h2', null, title), h('div', { class: 'rm-dialog-body' }, body), h('div', { class: 'rm-dialog-actions' }, buttons));
        const overlay = h('div', { class: 'rm-modal', onPointerdown: function (event) { if (event.target === overlay) closeDialog(); } }, card);
        el.root.appendChild(overlay);
        rm.dialog = overlay;
        const primary = buttons.filter(function (b) { return b.classList.contains('primary') || b.classList.contains('danger'); })[0];
        confirmOnEnter(card, primary);
        const first = card.querySelector('input, textarea, select') || primary || buttons[0];
        if (first) first.focus();
        return overlay;
    }
    /** The field of a text dialog: one line, or a text area when `spec.multiline` is set. */
    function textField(spec) {
        const attributes = { maxlength: String(spec.maxLength), 'aria-label': spec.label, spellcheck: 'false', placeholder: spec.placeholder || '' };
        if (!spec.multiline) return h('input', Object.assign({ type: 'text', value: spec.initial || '' }, attributes));
        const area = h('textarea', attributes);
        area.value = spec.initial || '';
        return area;
    }
    /**
     * A dialog that asks for one text.
     * @param {{title: string, intro?: string, label: string, initial?: string, maxLength: number, okLabel: string,
     *          onOk: function(string): void, emptyMessage?: string, multiline?: boolean, placeholder?: string}} spec
     */
    function textDialog(spec) {
        const input = textField(spec);
        const error = h('p', { class: 'rm-error', role: 'alert' });
        dialog(spec.title, [spec.intro ? h('p', null, spec.intro) : null, h('label', null, spec.label, input), error], [
            { label: 'Cancel', kind: 'ghost' },
            { label: spec.okLabel, kind: 'primary', run: function () {
                const value = input.value.trim();
                if (!value && spec.emptyMessage) { error.textContent = spec.emptyMessage; input.focus(); return false; }
                spec.onOk(value);
            } }
        ]);
        input.select();
    }
    /** One emoji: a single grapheme that is a pictograph. Swift decides in the end; this only saves a round trip. */
    function isEmojiText(value) {
        if (!value) return false;
        const parts = typeof Intl !== 'undefined' && Intl.Segmenter ? Array.from(new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(value)) : [value];
        return parts.length === 1 && /\p{Extended_Pictographic}|\p{Regional_Indicator}|\uFE0F/u.test(value);
    }
    function iconChoice(node, id) {
        const name = id.charAt(0).toUpperCase() + id.slice(1);
        return h('button', { type: 'button', 'data-icon': id, title: name, 'aria-label': name, 'aria-pressed': node.icon === id ? 'true' : 'false', onClick: function () {
            queueUpdate(node.id, { icon: id }, true);
            closeDialog();
        } }, icon(id, NODE_ICONS));
    }
    function iconGrid(node) {
        const grid = h('div', { class: 'rm-icongrid', role: 'group', 'aria-label': 'Built-in icons' });
        NODE_ICON_IDS.forEach(function (id) { grid.appendChild(iconChoice(node, id)); });
        return grid;
    }
    function iconDialog(node) {
        if (!node) return;
        const grid = iconGrid(node);
        const input = h('input', { type: 'text', 'aria-label': 'Emoji', maxlength: '16', spellcheck: 'false', placeholder: 'Paste or type one emoji', value: node.icon && !NODE_ICONS[node.icon] ? node.icon : '' });
        const error = h('p', { class: 'rm-error', role: 'alert' });
        const actions = [{ label: 'Cancel', kind: 'ghost' }];
        if (node.icon) actions.push({ label: 'Remove icon', kind: 'ghost', run: function () { queueUpdate(node.id, { icon: '' }, true); } });
        actions.push({ label: 'Use emoji', kind: 'primary', run: function () {
            const value = input.value.trim();
            if (!isEmojiText(value)) { error.textContent = 'Paste one emoji (macOS: Control-Command-Space).'; input.focus(); return false; }
            queueUpdate(node.id, { icon: value }, true);
        } });
        dialog('Icon for “' + node.title + '”', [grid, h('label', null, 'Or any emoji', input), error], actions, 'Choose an icon');
    }
    // ---- a picture on a node, beside its icon (REQ-017, DEC-018) -----------------------------------------------------------------
    const PICTURE_TYPES = ['image/png', 'image/jpeg', 'image/gif', 'image/webp'];
    const PICTURE_LIMIT = 6000000;   // the same limit as ResearchMapImages.sizeLimit in Swift
    function hasFiles(event) { return !!(event.dataTransfer && Array.prototype.indexOf.call(event.dataTransfer.types || [], 'Files') >= 0); }
    function firstFile(transfer) { return transfer && transfer.files && transfer.files.length ? transfer.files[0] : null; }
    /** Sends a picture that was chosen, dropped or pasted to Swift, which saves it in images/ beside the map and sets it on the node. Returns a one-line reason when it cannot. */
    function attachPicture(id, file) {
        if (!file || !nodeById(id)) return 'That node no longer exists.';
        if (PICTURE_TYPES.indexOf(file.type) < 0) return 'Use a PNG, JPEG, GIF or WebP picture.';
        if (file.size > PICTURE_LIMIT) return 'The picture is larger than 6 MB.';
        const reader = new FileReader();
        reader.onload = function () {
            const result = String(reader.result || ''), comma = result.indexOf(',');
            if (comma < 0) { toast('The picture could not be read.'); return; }
            send('attachImage', { id: id, name: file.name || 'image', data: result.slice(comma + 1) });
        };
        reader.onerror = function () { toast('The picture could not be read.'); };
        reader.readAsDataURL(file);
        return '';
    }
    function pictureDialog(node) {
        if (!node) return;
        const id = node.id;
        const input = h('input', { type: 'file', accept: PICTURE_TYPES.join(','), hidden: true, 'aria-label': 'Choose a picture file' });
        const preview = h('img', { class: 'rm-picture-preview', alt: '', hidden: true });
        const current = node.image ? imageURL(node.image) : null;
        if (current) { preview.src = current; preview.hidden = false; }
        const choose = h('button', { class: 'rm-btn', type: 'button', 'data-act': 'choose-picture', onClick: function () { input.click(); } }, 'Choose file…');
        const zone = h('div', { class: 'rm-dropzone', role: 'group', 'aria-label': 'Picture for this node' }, preview,
            h('span', null, 'Drop a picture here, paste it (⌘V), or choose a file. PNG, JPEG, GIF or WebP, up to 6 MB.'), choose, input);
        const error = h('p', { class: 'rm-error', role: 'alert' });
        const take = function (file) {
            const problem = attachPicture(id, file);
            if (problem) { error.textContent = problem; return; }
            closeDialog();
        };
        input.addEventListener('change', function () { take(firstFile(input)); });
        zone.addEventListener('dragover', function (event) { if (hasFiles(event)) { event.preventDefault(); zone.classList.add('over'); } });
        zone.addEventListener('dragleave', function () { zone.classList.remove('over'); });
        zone.addEventListener('drop', function (event) {
            zone.classList.remove('over');
            if (!hasFiles(event)) return;
            event.preventDefault();
            take(firstFile(event.dataTransfer));
        });
        const actions = [{ label: 'Cancel', kind: 'ghost' }];
        if (node.image) actions.push({ label: 'Remove picture', kind: 'ghost', run: function () { queueUpdate(id, { image: '' }, true); } });
        const overlay = dialog('Picture for “' + node.title + '”', [zone, error], actions, 'Choose a picture');
        overlay.addEventListener('paste', function (event) {
            const file = firstFile(event.clipboardData);
            if (!file) return;
            event.preventDefault();
            take(file);
        });
    }
    /** A picture dropped on a node of the canvas goes onto that node. */
    (function () {
        let over = '';
        const mark = function (id) {
            if (id === over) return;
            const old = over && rm.els.get(over);
            if (old) old.wrap.classList.remove('picture-drop');
            over = id;
            const entry = id && rm.els.get(id);
            if (entry) entry.wrap.classList.add('picture-drop');
        };
        const nodeAt = function (event) {
            const wrap = event.target && event.target.closest ? event.target.closest('.rm-node-wrap') : null;
            return wrap ? wrap.getAttribute('data-id') : '';
        };
        el.viewport.addEventListener('dragover', function (event) {
            const id = hasFiles(event) ? nodeAt(event) : '';
            mark(id);
            if (!id) return;
            event.preventDefault();
            event.dataTransfer.dropEffect = 'copy';
        });
        el.viewport.addEventListener('dragleave', function (event) { if (!event.relatedTarget || !el.viewport.contains(event.relatedTarget)) mark(''); });
        el.viewport.addEventListener('drop', function (event) {
            mark('');
            const id = hasFiles(event) ? nodeAt(event) : '';
            if (!id) return;
            event.preventDefault();
            event.stopPropagation();
            const problem = attachPicture(id, firstFile(event.dataTransfer));
            if (problem) toast(problem); else select(id);
        });
    })();

    function addChildDialog(parent) {
        textDialog({ title: 'Add child node', intro: 'Parent node: ' + parent.title, label: 'Child node name', maxLength: MAX_TITLE, okLabel: 'Add',
            onOk: function (title) { send('addChild', { parent: parent.id, title: title }); }, emptyMessage: 'Enter a node name.' });
    }
    function editDialog(node) {
        textDialog({ title: 'Edit node', label: 'Node name', initial: node.title, maxLength: MAX_TITLE, okLabel: 'Save',
            onOk: function (title) { send('update', { id: node.id, title: title }); }, emptyMessage: 'Enter a node name.' });
    }
    function developDialog(node) {
        textDialog({ title: 'Expand topic', intro: 'The AI adds child nodes under “' + node.title + '”.', label: 'Direction (optional)', maxLength: 500, okLabel: 'Expand',
            onOk: function (direction) { send('develop', { id: node.id, direction: direction }); },
            placeholder: 'e.g. compare the options, or focus on the costs' });
    }
    function correctDialog(node) {
        textDialog({ title: 'Correct node', intro: 'The AI checks “' + node.title + '” against the project and the web and fixes only this node.', label: 'What is wrong with it?',
            maxLength: 2000, okLabel: 'Correct', onOk: function (note) { send('correct', { id: node.id, note: note }); }, emptyMessage: 'Say what is wrong with this node.',
            multiline: true, placeholder: 'e.g. the cache is not LRU, it evicts by size' });
    }
    function drawDialog(node) {
        textDialog({ title: 'Draw a diagram', intro: 'The AI draws a diagram of “' + node.title + '” as a child node.', label: 'What should it show?', maxLength: 500, okLabel: 'Draw',
            onOk: function (text) { send('draw', { id: node.id, kind: 'custom', instruction: text }); }, emptyMessage: 'Say what the diagram should show.',
            multiline: true, placeholder: 'e.g. the retry rules as a decision flow' });
    }
    // ---- language of an export and of a translation (REQ-013, REQ-014) -------------------------------------------------------------
    function savedLanguage(key) { try { return localStorage.getItem(key) || ''; } catch (e) { return ''; } }
    function saveLanguage(key, value) {
        try { localStorage.setItem(key, value); } catch (e) {
            // The choice is only a convenience: the picker starts from its default the next time.
            console.warn('[research-map] the language choice was not saved', e && e.name);
        }
    }
    function snapshotLanguages() {
        return (rm.snap && rm.snap.languages && rm.snap.languages.length) ? rm.snap.languages : [{ code: 'en', name: 'English' }];
    }
    /** Puts the choice made last time back into the picker, or the fallback when there is none. */
    function restoreLanguage(select, other, saved, fallback) {
        const known = Array.prototype.some.call(select.options, function (o) { return o.value === saved; });
        if (!saved) select.value = fallback;
        else if (known) select.value = saved;
        else { select.value = '__other'; other.value = saved; other.hidden = false; }
    }
    /** A language picker: the languages of the snapshot, optionally "the map's own language" first, and Other… with a field to type one. */
    function languagePicker(storageKey, withOwn) {
        const languages = snapshotLanguages();
        const select = h('select', { 'aria-label': 'Language' });
        if (withOwn) select.appendChild(h('option', { value: '' }, 'The language of the map'));
        languages.forEach(function (l) { select.appendChild(h('option', { value: l.name }, l.name)); });
        select.appendChild(h('option', { value: '__other' }, 'Other…'));
        const other = h('input', { type: 'text', maxlength: '40', 'aria-label': 'Language name', placeholder: 'e.g. Japanese', spellcheck: 'false', hidden: true });
        restoreLanguage(select, other, savedLanguage(storageKey), withOwn ? '' : languages[0].name);
        select.addEventListener('change', function () { other.hidden = select.value !== '__other'; if (!other.hidden) other.focus(); });
        return {
            nodes: [h('label', null, 'Language', select), other],
            /** The chosen language name, '' for the map's own, or null with a message when Other… is empty. */
            value: function () { return select.value === '__other' ? other.value.trim().replace(/\s+/g, ' ') : select.value; },
            needsName: function () { return select.value === '__other' && !other.value.trim(); },
            remember: function () { saveLanguage(storageKey, select.value === '__other' ? other.value.trim() : select.value); },
            focusOther: function () { other.focus(); }
        };
    }
    function exportDialog(kind) {
        if (aiBusy()) { toast(BUSY_HINT); return; }
        const picker = languagePicker('mvMapLang:export', true);
        const error = h('p', { class: 'rm-error', role: 'alert' });
        const pdf = kind === 'pdf';
        dialog(pdf ? 'Export as PDF' : 'Export as Markdown report',
            [h('p', null, 'The AI writes a report of the whole map as a document to share: an introduction, the story of each branch, conclusions and open questions, with the map’s diagrams and pictures where they belong. It takes a few minutes.'), picker.nodes, error],
            [{ label: 'Cancel', kind: 'ghost' },
             { label: pdf ? 'Export…' : 'Export', kind: 'primary', run: function () {
                 if (picker.needsName()) { error.textContent = 'Type the name of the language.'; picker.focusOther(); return false; }
                 picker.remember();
                 send('export', { kind: kind, language: picker.value() });
             } }], pdf ? 'Export as PDF' : 'Export as Markdown report');
    }
    function translateDialog() {
        if (aiBusy()) { toast(BUSY_HINT); return; }
        const picker = languagePicker('mvMapLang:translate', false);
        const mode = h('select', { 'aria-label': 'Result' },
            h('option', { value: 'copy' }, 'A new map next to this one'),
            h('option', { value: 'replace' }, 'Replace this map (a copy is saved first)'));
        const error = h('p', { class: 'rm-error', role: 'alert' });
        dialog('Translate map',
            [h('p', null, 'The AI translates the question and the text of every node. The structure, the sources and the links stay exactly as they are.'), picker.nodes, h('label', null, 'Result', mode), error],
            [{ label: 'Cancel', kind: 'ghost' },
             { label: 'Translate', kind: 'primary', run: function () {
                 if (picker.needsName() || !picker.value()) { error.textContent = 'Choose or type a language.'; picker.focusOther(); return false; }
                 picker.remember();
                 send('translate', { language: picker.value(), mode: mode.value });
             } }], 'Translate map');
    }
    function nodeOptions(nodes) {
        const depth = function (n) { let d = 0, cur = n, guard = 0; while (cur && cur.parent && guard++ < 100) { d++; cur = rm.snap.byId.get(cur.parent); } return d; };
        return nodes.map(function (n) { return h('option', { value: n.id }, ' '.repeat(Math.min(depth(n), 6)) + n.title); });
    }
    function linkDialog(node) {
        const nodes = rm.snap.nodes;
        const from = h('select', { 'aria-label': 'First node' }, nodeOptions(nodes));
        const to = h('select', { 'aria-label': 'Second node' }, nodeOptions(nodes));
        from.value = node.id;
        const other = nodes.filter(function (n) { return n.id !== node.id; })[0];
        if (other) to.value = other.id;
        const error = h('p', { class: 'rm-error', role: 'alert' });
        dialog('Add logical connection', [h('label', null, 'First node', from), h('label', null, 'Second node', to), error], [
            { label: 'Cancel', kind: 'ghost' },
            { label: 'Add', kind: 'primary', run: function () {
                if (from.value === to.value) { error.textContent = 'Select two different nodes.'; return false; }
                if (rm.snap.links.some(function (l) { return (l.from === from.value && l.to === to.value) || (l.from === to.value && l.to === from.value); })) { error.textContent = 'This connection already exists.'; return false; }
                send('link', { from: from.value, to: to.value });
            } }
        ]);
    }
    function descendantIds(id) {
        const ids = [id];
        for (let i = 0; i < ids.length; i++) rm.snap.nodes.forEach(function (n) { if (n.parent === ids[i] && ids.indexOf(n.id) < 0) ids.push(n.id); });
        return ids;
    }
    function deleteDialog(node) {
        const below = descendantIds(node.id).length - 1;
        const message = 'Delete node “' + node.title + '”' + (below > 0 ? ' and its child nodes (' + below + ')' : '') + '? Its logical connections will also be deleted.';
        dialog('Delete node', h('p', null, message), [
            { label: 'Cancel', kind: 'ghost' },
            { label: 'Delete', kind: 'danger', run: function () { rm.fallbackSelect = node.parent; send('delete', { id: node.id }); } }
        ]);
    }
})(/** @type {any} */ (window).MVResearchMapView);
