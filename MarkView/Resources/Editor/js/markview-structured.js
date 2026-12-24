        // STRUCTURED DATA SUPPORT (JSON / XML / YAML)
        // ============================================================================

        window.setStructuredContent = function(content, fileType) {
            DOM.editor.value = content;
            state.markdown = content;
            state.fileType = fileType;
            wysiwygDirty = false;
            switchToStructuredView();
        };

        function switchToStructuredView() {
            state.mode = 'structured';
            if (typeof leaveInsightView === 'function') leaveInsightView();
            state.markdown = DOM.editor.value; // sync from source textarea
            DOM.editorPane.style.display = 'none';
            DOM.previewPane.style.display = 'flex';
            DOM.previewPane.style.flexDirection = 'column';
            DOM.rendered.contentEditable = 'false';
            DOM.statusMode.textContent = state.fileType.toUpperCase();
            document.getElementById('mode-toggle').textContent = 'Source ↗';
            document.getElementById('wysiwyg-toolbar').style.display = 'none';
            renderStructuredContent();
        }

        function switchToStructuredSource() {
            state.mode = 'structured-source';
            if (state.fileType === 'json' || state.fileType === 'yaml') { openStructSourceEditor(); return; }
            if (typeof leaveInsightView === 'function') leaveInsightView();
            DOM.editorPane.style.display = 'flex';
            DOM.previewPane.style.display = 'none';
            DOM.statusMode.textContent = state.fileType.toUpperCase() + ' Source';
            document.getElementById('wysiwyg-toolbar').style.display = 'none';
            document.getElementById('mode-toggle').textContent = 'Tree ↗';
            // Apply current font size to source editor
            const currentSize = getComputedStyle(DOM.rendered).fontSize;
            if (currentSize) DOM.editor.style.fontSize = currentSize;
            DOM.editor.focus();
        }

        function renderStructuredContent() {
            // JSON Canvas gets its own interactive renderer (markview-canvas.js);
            // json/xml/yaml fall through to the fold-tree below.
            if (state.fileType === 'canvas') {
                if (typeof window.renderCanvasView === 'function') window.renderCanvasView();
                return;
            }
            if (typeof window.leaveCanvasView === 'function') window.leaveCanvasView();
            let html = '';
            try {
                html = structTreeHTML();
            } catch (e) {
                // Parse error — show error + syntax-highlighted source
                html = structParseErrorHTML(e);
            }
            wireStructEditing();
            const collapsed = collapsedStructPaths();
            DOM.rendered.innerHTML = html;
            wireStructTreeControls();
            restoreCollapsedStructPaths(collapsed);
        }

        /** The fold tree of the document, and its headings sent to the Contents panel; throws when the text does not parse. */
        function structTreeHTML() {
            if (state.fileType === 'json') return editableStructTreeHTML(JSON.parse(state.markdown));
            if (state.fileType === 'xml') return xmlStructTreeHTML();
            if (state.fileType === 'yaml') return editableStructTreeHTML(jsyaml.load(state.markdown));
            return '';
        }

        function editableStructTreeHTML(parsed) {
            const html = '<div class="struct-tree struct-editable">' + renderStructToolbar() + renderJSON(parsed, '', true, []) + '</div>';
            extractStructHeadings(parsed, state.fileType);
            return html;
        }

        function xmlStructTreeHTML() {
            const parser = new DOMParser();
            const doc = parser.parseFromString(state.markdown, 'text/xml');
            const parseError = doc.querySelector('parsererror');
            if (parseError) throw new Error(parseError.textContent);
            const html = '<div class="struct-tree">' + renderStructToolbar() + renderXML(doc.documentElement, '', true) + '</div>';
            extractStructHeadings(doc.documentElement, 'xml');
            return html;
        }

        function structParseErrorHTML(error) {
            const html = '<div class="struct-error">Parse Error: ' + window.mvKit.escapeHtml(error.message) + '</div>'
                 + '<pre class="language-' + state.fileType + '" style="padding:12px;margin:0;overflow:auto;"><code>'
                 + window.mvKit.escapeHtml(state.markdown) + '</code></pre>';
            if (typeof Prism !== 'undefined') {
                setTimeout(() => Prism.highlightAllUnder(DOM.rendered), 50);
            }
            return html;
        }

        /** Wire up toggle buttons and toolbar actions. */
        function wireStructTreeControls() {
            DOM.rendered.querySelectorAll('.struct-toggle').forEach(el => {
                el.addEventListener('click', () => toggleStructNode(el));
            });
            DOM.rendered.querySelectorAll('[data-struct-action]').forEach(btn => {
                btn.addEventListener('click', () => runStructAction(btn.getAttribute('data-struct-action')));
            });
        }

        function runStructAction(action) {
            if (action === 'foldAll') structFoldAll();
            else if (action === 'unfoldAll') structUnfoldAll();
            else if (action === 'format') structFormat();
            else if (action === 'minify') structMinify();
            else if (action === 'toggleMode') toggleStructMode();
        }

        function renderStructToolbar() {
            return '<div class="struct-toolbar">'
                + '<button data-struct-action="foldAll">Fold All</button>'
                + '<button data-struct-action="unfoldAll">Unfold All</button>'
                + (state.fileType !== 'xml' ? '<button data-struct-action="format">Format</button>' : '')
                + (state.fileType !== 'xml' ? '<button data-struct-action="minify">Minify</button>' : '')
                + '<span class="spacer"></span>'
                + (state.fileType !== 'xml' ? '<span class="struct-hint">Double-click a value or key to edit · hover a line for + and ×</span>' : '')
                + '<button data-struct-action="toggleMode">' + (state.mode === 'structured' ? 'Source ↗' : 'Tree ↗') + '</button>'
                + '</div>';
        }

        // --- JSON / YAML tree renderer ---
        function renderJSON(value, key, isLast, path) {
            path = path || [];
            const scalar = jsonScalarHTML(value);
            if (scalar !== null) return renderJSONLeaf(key, scalar, isLast, path);
            return renderJSONContainer(value, key, isLast, path);
        }

        /** The markup of a value that has no children, or null for an object or an array. */
        function jsonScalarHTML(value) {
            if (value === null) return '<span class="struct-null struct-value">null</span>';
            if (typeof value === 'boolean') return '<span class="struct-boolean struct-value">' + value + '</span>';
            if (typeof value === 'number') return '<span class="struct-number struct-value">' + value + '</span>';
            if (typeof value === 'string') return '<span class="struct-string struct-value">"' + window.mvKit.escapeHtml(value) + '"</span>';
            if (value instanceof Date) return '<span class="struct-string struct-value">' + window.mvKit.escapeHtml(value.toISOString()) + '</span>';
            return null;
        }

        /** The key and colon in front of a value; nothing for the root. */
        function jsonKeyHTML(key) {
            if (key === '') return '';
            return '<span class="struct-key">' + (typeof key === 'number' ? key : '"' + window.mvKit.escapeHtml(String(key)) + '"') + '</span><span class="struct-colon">: </span>';
        }

        function renderJSONContainer(value, key, isLast, path) {
            const isArray = Array.isArray(value);
            const entries = isArray ? value.map((v, i) => [i, v]) : Object.entries(value);
            const open = isArray ? '[' : '{';
            const close = isArray ? ']' : '}';
            const count = entries.length;
            const id = 'sn-' + Math.random().toString(36).substr(2, 8);

            let html = '<div class="struct-node" id="' + id + '" data-path="' + window.mvKit.escapeHtml(JSON.stringify(path)) + '" data-container="' + (isArray ? 'array' : 'object') + '">';
            html += '<div class="struct-line">';
            html += '<span class="struct-toggle" data-target="' + id + '-children">▼</span>';
            html += jsonKeyHTML(key);
            html += '<span class="struct-bracket">' + open + '</span>';
            html += '<span class="struct-count">' + count + (count === 1 ? ' item' : ' items') + '</span>';
            html += structActions(path, true);
            html += '</div>';
            html += '<div class="struct-children" id="' + id + '-children">';
            entries.forEach(([k, v], i) => {
                html += renderJSON(v, k, i === entries.length - 1, path.concat([k]));
            });
            html += '</div>';
            html += '<div class="struct-line"><span class="struct-placeholder"></span><span class="struct-bracket">' + close + '</span>' + (isLast ? '' : '<span class="struct-comma">,</span>') + '</div>';
            html += '</div>';
            return html;
        }

        function renderJSONLeaf(key, valueHtml, isLast, path) {
            let html = '<div class="struct-node" data-path="' + window.mvKit.escapeHtml(JSON.stringify(path || [])) + '"><div class="struct-line"><span class="struct-placeholder"></span>';
            html += jsonKeyHTML(key);
            html += valueHtml;
            if (!isLast) html += '<span class="struct-comma">,</span>';
            html += structActions(path || [], false);
            html += '</div></div>';
            return html;
        }

        /** + (add to an object or array) and × (delete), shown on hover. */
        function structActions(path, isContainer) {
            let html = '<span class="struct-actions">';
            if (isContainer) html += '<button class="struct-act" data-act="add" title="Add an item">+</button>';
            if (path.length) html += '<button class="struct-act" data-act="delete" title="Delete">×</button>';
            return html + '</span>';
        }

        // --- XML tree renderer ---
        function renderXML(node, indent, isLast) {
            if (node.nodeType !== Node.ELEMENT_NODE) return renderXMLNonElement(node);

            const children = Array.from(node.childNodes).filter(c => c.nodeType === Node.ELEMENT_NODE || (c.nodeType === Node.TEXT_NODE && c.textContent.trim()));
            const hasChildren = children.length > 0;
            const id = 'sn-' + Math.random().toString(36).substr(2, 8);
            const attrs = xmlAttributesHTML(node);

            let html = '<div class="struct-node" id="' + id + '">';
            html += '<div class="struct-line">';
            if (hasChildren) {
                html += '<span class="struct-toggle" data-target="' + id + '-children">▼</span>';
            } else {
                html += '<span class="struct-placeholder"></span>';
            }
            html += '<span class="struct-bracket">&lt;</span><span class="struct-tag">' + window.mvKit.escapeHtml(node.tagName) + '</span>' + attrs;

            if (!hasChildren) return html + xmlLeafEndHTML(node) + '</div></div>';

            html += '<span class="struct-bracket">&gt;</span>';
            html += '<span class="struct-count">' + children.length + '</span>';
            html += '</div>';
            html += '<div class="struct-children" id="' + id + '-children">';
            children.forEach((child, i) => {
                html += renderXML(child, indent + '  ', i === children.length - 1);
            });
            html += '</div>';
            html += '<div class="struct-line"><span class="struct-placeholder"></span><span class="struct-bracket">&lt;/</span><span class="struct-tag">' + window.mvKit.escapeHtml(node.tagName) + '</span><span class="struct-bracket">&gt;</span></div>';
            html += '</div>';
            return html;
        }

        /** A text or comment node; any other kind (and blank text) draws nothing. */
        function renderXMLNonElement(node) {
            if (node.nodeType === Node.TEXT_NODE) {
                const text = node.textContent.trim();
                if (!text) return '';
                return '<div class="struct-node"><div class="struct-line"><span class="struct-placeholder"></span><span class="struct-text">' + window.mvKit.escapeHtml(text) + '</span></div></div>';
            }
            if (node.nodeType === Node.COMMENT_NODE) {
                return '<div class="struct-node"><div class="struct-line"><span class="struct-placeholder"></span><span class="struct-comment">&lt;!-- ' + window.mvKit.escapeHtml(node.textContent) + ' --&gt;</span></div></div>';
            }
            return '';
        }

        function xmlAttributesHTML(node) {
            let attrs = '';
            for (const attr of node.attributes) {
                attrs += ' <span class="struct-attr-name">' + window.mvKit.escapeHtml(attr.name) + '</span>=<span class="struct-attr-value">"' + window.mvKit.escapeHtml(attr.value) + '"</span>';
            }
            return attrs;
        }

        /** The end of the tag of an element without children: self-closing or text-only. */
        function xmlLeafEndHTML(node) {
            const textContent = node.textContent.trim();
            if (!textContent || textContent.length >= 80) return '<span class="struct-bracket"> /&gt;</span>';
            return '<span class="struct-bracket">&gt;</span><span class="struct-text">' + window.mvKit.escapeHtml(textContent) + '</span>'
                + '<span class="struct-bracket">&lt;/</span><span class="struct-tag">' + window.mvKit.escapeHtml(node.tagName) + '</span><span class="struct-bracket">&gt;</span>';
        }

        // --- Fold/unfold ---
        function toggleStructNode(toggleEl) {
            const targetId = toggleEl.getAttribute('data-target');
            const children = document.getElementById(targetId);
            if (!children) return;
            const collapsed = children.classList.toggle('collapsed');
            toggleEl.textContent = collapsed ? '▶' : '▼';
            toggleEl.classList.toggle('collapsed', collapsed);
        }

        /** The Contents panel asks to show a key: the node of the tree viewer at `path` (a JSON array of keys
         *  and indexes) is opened up to, scrolled to and flashed; in a source view the line is selected. */
        window.revealStructure = function(pathJSON, line) {
            if (state.mode !== 'structured') {
                if (typeof window.documentGotoLine === 'function') window.documentGotoLine(line);
                return true;
            }
            const node = Array.from(DOM.rendered.querySelectorAll('.struct-node[data-path]'))
                .find(function(n) { return n.getAttribute('data-path') === pathJSON; });
            if (!node) return false;
            // Open every folded container the node sits in.
            for (let el = node.parentElement; el && el !== DOM.rendered; el = el.parentElement) {
                if (el.classList && el.classList.contains('struct-children') && el.classList.contains('collapsed')) {
                    el.classList.remove('collapsed');
                    const toggle = DOM.rendered.querySelector('.struct-toggle[data-target="' + el.id + '"]');
                    if (toggle) { toggle.textContent = '▼'; toggle.classList.remove('collapsed'); }
                }
            }
            const row = node.querySelector('.struct-line') || node;
            row.scrollIntoView({ block: 'center' });
            row.classList.add('struct-revealed');
            setTimeout(function() { row.classList.remove('struct-revealed'); }, 2200);
            return true;
        };

        window.structFoldAll = function() {
            DOM.rendered.querySelectorAll('.struct-children').forEach(el => { el.classList.add('collapsed'); });
            DOM.rendered.querySelectorAll('.struct-toggle').forEach(el => { el.textContent = '▶'; el.classList.add('collapsed'); });
        };
        window.structUnfoldAll = function() {
            DOM.rendered.querySelectorAll('.struct-children').forEach(el => { el.classList.remove('collapsed'); });
            DOM.rendered.querySelectorAll('.struct-toggle').forEach(el => { el.textContent = '▼'; el.classList.remove('collapsed'); });
        };
        window.structFormat = function() {
            try {
                if (state.fileType === 'json') {
                    const parsed = JSON.parse(state.markdown);
                    const formatted = JSON.stringify(parsed, null, 2);
                    DOM.editor.value = formatted;
                    state.markdown = formatted;
                    renderStructuredContent();
                    sendToSwift('contentChanged', { markdown: formatted, html: '' });
                } else if (state.fileType === 'yaml') {
                    const formatted = window.MVData ? window.MVData.YAML.parseDocument(state.markdown).toString({ indent: 2 })
                                                    : jsyaml.dump(jsyaml.load(state.markdown), { indent: 2 });
                    DOM.editor.value = formatted;
                    state.markdown = formatted;
                    renderStructuredContent();
                    sendToSwift('contentChanged', { markdown: formatted, html: '' });
                }
            } catch(e) {
                console.warn('structured: not formatted, the text is left as it is', e.name);
            }
        };
        window.structMinify = function() {
            try {
                if (state.fileType === 'json') {
                    const parsed = JSON.parse(state.markdown);
                    const minified = JSON.stringify(parsed);
                    DOM.editor.value = minified;
                    state.markdown = minified;
                    renderStructuredContent();
                    sendToSwift('contentChanged', { markdown: minified, html: '' });
                }
            } catch(e) {
                console.warn('structured: not minified, the text is left as it is', e.name);
            }
        };
        window.toggleStructMode = function() {
            if (state.mode === 'structured') {
                switchToStructuredSource();
            } else {
                // Re-parse from the source editor
                closeStructSourceEditor();
                state.markdown = DOM.editor.value;
                switchToStructuredView();
            }
        };

        // --- Structure headings for TOC ---
        function extractStructHeadings(data, type) {
            const headings = [];
            function addHeading(text, level) {
                headings.push({ id: 'struct-h-' + headings.length, level: level, text: text });
            }
            if (type === 'json' || type === 'yaml') {
                addKeyHeadings(data, 1, addHeading);
            } else if (type === 'xml') {
                // data is the root element
                addElementHeadings(data, 1, addHeading);
            }
            sendToSwift('headingsUpdated', headings);
        }

        /** The keys of an object, two levels deep. */
        function addKeyHeadings(data, level, addHeading) {
            if (!data || typeof data !== 'object' || Array.isArray(data)) return;
            for (const key of Object.keys(data)) {
                addHeading(key, level);
                if (level < 2) addKeyHeadings(data[key], level + 1, addHeading);
            }
        }

        /** The tags of an element and of its descendants, three levels deep. */
        function addElementHeadings(element, level, addHeading) {
            addHeading(element.tagName, level);
            if (level >= 3) return;
            for (const child of element.children) addElementHeadings(child, level + 1, addHeading);
        }

        // Override mode toggle for structured files
        const originalToggleMode = typeof toggleMode === 'function' ? toggleMode : null;
        function toggleModeWrapper() {
            // Insight mode does not participate in editor source/preview toggling.
            if (state.mode === 'insight') return;
            if (state.fileType !== 'markdown') {
                toggleStructMode();
            } else if (originalToggleMode) {
                originalToggleMode();
            }
        }
