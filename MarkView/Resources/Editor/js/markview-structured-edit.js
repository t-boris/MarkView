        // STRUCTURED DATA: editing JSON / YAML in the tree, and their source view.
        // Shares the classic-script scope of markview-structured.js, which loads right before it.
        // ============================================================================

        // --- Editing JSON / YAML (Task 84) ------------------------------------------------

        /** Paths of collapsed containers, to keep them collapsed after an edit re-renders the tree. */
        function collapsedStructPaths() {
            const out = new Set();
            DOM.rendered.querySelectorAll('.struct-node[data-path] > .struct-children.collapsed').forEach(el => out.add(el.parentElement.dataset.path));
            return out;
        }
        function restoreCollapsedStructPaths(paths) {
            if (!paths || !paths.size) return;
            DOM.rendered.querySelectorAll('.struct-node[data-path]').forEach(node => {
                if (!paths.has(node.dataset.path)) return;
                const children = node.querySelector(':scope > .struct-children');
                const toggle = node.querySelector(':scope > .struct-line > .struct-toggle');
                if (children) children.classList.add('collapsed');
                if (toggle) { toggle.textContent = '▶'; toggle.classList.add('collapsed'); }
            });
        }

        /** The indentation the JSON file uses (2 or 4 spaces, or a tab), to keep it on save. */
        function jsonIndent(text) {
            const m = text.match(/\n([ \t]+)\S/);
            if (!m) return 2;
            return m[1][0] === '\t' ? '\t' : m[1].length;
        }

        /** Text typed for a value: JSON literals (numbers, true, null, "…", {…}, […]) or plain text. */
        function parseTypedValue(text) {
            const t = text.trim();
            if (t === '') return '';
            try { return JSON.parse(t); } catch (e) { return text; }
        }

        function loadYAMLLibrary() {
            if (window.MVData) return Promise.resolve(window.MVData);
            return new Promise((resolve, reject) => {
                const script = document.createElement('script');
                script.src = 'vendor/js/data.bundle.js';
                script.onload = () => resolve(window.MVData);
                script.onerror = () => reject(new Error('YAML editing library missing'));
                document.head.appendChild(script);
            });
        }

        /** Apply `change(document)` and save the new text into the tab (not to disk: ⌘S does that). */
        async function editStructured(change) {
            const next = state.fileType === 'json' ? editedJSONText(change) : await editedYAMLText(change);
            DOM.editor.value = next;
            state.markdown = next;
            renderStructuredContent();
            sendToSwift('contentChanged', { markdown: next, html: '' });
        }

        /** The JSON text after `change`, with the file's indentation and final newline. */
        function editedJSONText(change) {
            const data = JSON.parse(state.markdown);
            const result = change(jsonDocumentOperations(data));
            return JSON.stringify(result === undefined ? data : result, null, jsonIndent(state.markdown)) + (state.markdown.endsWith('\n') ? '\n' : '');
        }

        function jsonParentOf(data, path) { return path.slice(0, -1).reduce((o, k) => o[k], data); }

        /** The operations a change may use on parsed JSON; `set` of the root returns the new document. */
        function jsonDocumentOperations(data) {
            return {
                get: (path) => path.reduce((o, k) => o[k], data),
                set: (path, value) => { if (!path.length) return value; jsonParentOf(data, path)[path[path.length - 1]] = value; },
                remove: (path) => { const parent = jsonParentOf(data, path); const key = path[path.length - 1];
                                    if (Array.isArray(parent)) parent.splice(key, 1); else delete parent[key]; },
                rename: (path, name) => { const parent = jsonParentOf(data, path); const old = path[path.length - 1];
                                          const rebuilt = {}; for (const k of Object.keys(parent)) rebuilt[k === old ? name : k] = parent[k];
                                          for (const k of Object.keys(parent)) delete parent[k]; Object.assign(parent, rebuilt); },
            };
        }

        /** The YAML text after `change`; the document model keeps comments and layout. */
        async function editedYAMLText(change) {
            const { YAML } = await loadYAMLLibrary();
            const doc = YAML.parseDocument(state.markdown);
            change({
                get: (path) => doc.getIn(path),
                set: (path, value) => { if (!path.length) doc.contents = doc.createNode(value); else doc.setIn(path, doc.createNode(value)); },
                remove: (path) => doc.deleteIn(path),
                rename: (path, name) => renameYAMLKey(doc, path, name),
            });
            return doc.toString();
        }

        function renameYAMLKey(doc, path, name) {
            const parent = path.length > 1 ? doc.getIn(path.slice(0, -1), true) : doc.contents;
            const pair = parent && parent.items && parent.items.find(p => p.key && (p.key.value ?? p.key) == path[path.length - 1]);
            // Keep the key node (its comments stay with it); only its text changes.
            if (pair && pair.key && typeof pair.key === 'object' && 'value' in pair.key) pair.key.value = name;
            else if (pair) pair.key = doc.createNode(name);
        }

        function inlineEditor(anchor, initial, onCommit) {
            const input = document.createElement('input');
            input.className = 'struct-inline-input';
            input.value = initial;
            input.size = Math.max(8, Math.min(60, initial.length + 2));
            anchor.replaceWith(input);
            input.focus();
            input.select();
            let done = false;
            const finish = (commit) => {
                if (done) return;
                done = true;
                if (commit && input.value !== initial) onCommit(input.value);
                else renderStructuredContent();
            };
            input.addEventListener('keydown', e => {
                if (e.key === 'Enter') { e.preventDefault(); finish(true); }
                else if (e.key === 'Escape') { e.preventDefault(); finish(false); }
                e.stopPropagation();
            });
            input.addEventListener('blur', () => finish(true));
        }

        let structEditingWired = false;
        function wireStructEditing() {
            if (structEditingWired) return;
            structEditingWired = true;
            DOM.rendered.addEventListener('dblclick', onStructDoubleClick);
            DOM.rendered.addEventListener('click', onStructActionClick);
        }

        function isEditableStructTree() {
            return state.mode === 'structured' && (state.fileType === 'json' || state.fileType === 'yaml');
        }

        /** A double click on a value or a key edits it in place. */
        function onStructDoubleClick(e) {
            if (!isEditableStructTree()) return;
            const node = e.target.closest('.struct-node[data-path]');
            if (!node) return;
            const path = JSON.parse(node.dataset.path);
            const valueEl = e.target.closest('.struct-value');
            const keyEl = e.target.closest('.struct-key');
            if (valueEl && node.contains(valueEl)) editStructValue(valueEl, path);
            else if (keyEl && path.length && typeof path[path.length - 1] === 'string') editStructKey(keyEl, path);
        }

        function editStructValue(valueEl, path) {
            const raw = valueEl.classList.contains('struct-string') ? valueEl.textContent.replace(/^"|"$/g, '') : valueEl.textContent;
            const shown = valueEl.classList.contains('struct-string') ? JSON.stringify(raw) : raw;
            inlineEditor(valueEl, shown, text => editStructured(doc => doc.set(path, parseTypedValue(text))).catch(showStructEditError));
        }

        function editStructKey(keyEl, path) {
            inlineEditor(keyEl, String(path[path.length - 1]), name => {
                if (!name.trim()) return renderStructuredContent();
                editStructured(doc => doc.rename(path, name)).catch(showStructEditError);
            });
        }

        /** The + and × buttons of a line. */
        function onStructActionClick(e) {
            const button = e.target.closest('.struct-act');
            if (!button || state.mode !== 'structured') return;
            e.stopPropagation();
            const node = button.closest('.struct-node[data-path]');
            const path = JSON.parse(node.dataset.path);
            if (button.dataset.act === 'delete') {
                editStructured(doc => doc.remove(path)).catch(showStructEditError);
            } else if (node.dataset.container === 'array') {
                editStructured(doc => appendStructItem(doc, path)).catch(showStructEditError);
            } else {
                addStructKey(button, path);
            }
        }

        function appendStructItem(doc, path) {
            const list = doc.get(path);
            const length = Array.isArray(list) ? list.length : (list && list.items ? list.items.length : 0);
            doc.set(path.concat([length]), null);
        }

        /** Ask for the key on the line itself. */
        function addStructKey(button, path) {
            const placeholder = document.createElement('span');
            button.parentElement.appendChild(placeholder);
            inlineEditor(placeholder, 'newKey', name => {
                if (!name.trim()) return renderStructuredContent();
                editStructured(doc => doc.set(path.concat([name]), null)).catch(showStructEditError);
            });
        }

        function showStructEditError(error) {
            renderStructuredContent();
            const bar = document.createElement('div');
            bar.className = 'struct-error';
            bar.textContent = 'Could not change: ' + (error && error.message || error);
            DOM.rendered.prepend(bar);
        }

        // --- Source view for JSON / YAML: the plain editor (find, go to line and ⌘S work there),
        // with a line under the toolbar saying whether the text parses. ---
        function structSourceStatus() {
            let bar = document.getElementById('struct-source-status');
            if (!bar) {
                bar = document.createElement('div');
                bar.id = 'struct-source-status';
                bar.className = 'struct-source-status';
                DOM.editorPane.insertBefore(bar, DOM.editorPane.firstChild);
                DOM.editor.addEventListener('input', () => {
                    if (state.mode !== 'structured-source') return;
                    clearTimeout(bar.t);
                    bar.t = setTimeout(validateStructSource, 250);
                });
            }
            return bar;
        }

        function validateStructSource() {
            const bar = structSourceStatus();
            const text = DOM.editor.value;
            try {
                if (state.fileType === 'json') JSON.parse(text); else jsyaml.load(text);
                bar.textContent = 'Valid ' + state.fileType.toUpperCase();
                bar.className = 'struct-source-status ok';
            } catch (e) {
                bar.textContent = state.fileType.toUpperCase() + ': ' + e.message.split('\n')[0];
                bar.className = 'struct-source-status bad';
            }
        }

        function openStructSourceEditor() {
            DOM.editorPane.style.display = 'flex';
            DOM.previewPane.style.display = 'none';
            DOM.statusMode.textContent = state.fileType.toUpperCase() + ' Source';
            document.getElementById('wysiwyg-toolbar').style.display = 'none';
            document.getElementById('mode-toggle').textContent = 'Tree ↗';
            const currentSize = getComputedStyle(DOM.rendered).fontSize;
            if (currentSize) DOM.editor.style.fontSize = currentSize;
            structSourceStatus().style.display = '';
            validateStructSource();
            DOM.editor.focus();
        }

        function closeStructSourceEditor() {
            const bar = document.getElementById('struct-source-status');
            if (bar) bar.style.display = 'none';
        }

        // A new file closes the source editor.
        const origSetStructuredForSource = window.setStructuredContent;
        window.setStructuredContent = function(content, fileType) {
            closeStructSourceEditor();
            return origSetStructuredForSource(content, fileType);
        };
