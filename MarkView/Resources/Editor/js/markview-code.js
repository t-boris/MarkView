        // ============================================================================
        // Code viewer — CodeMirror 6 (vendor/js/codemirror.bundle.js, loaded on first use),
        // read-only until the person presses Edit. Swift calls setCodeContent(text, language,
        // fileName) for any source file; every other content entry point leaves the code view.
        // Typing is sent to Swift as `contentChanged` (the tab becomes modified, ⌘S saves).
        //
        // This file builds the page's elements and holds `mvCodePage`, the state the other
        // markview-code-*.js files share: the formatted-Markdown viewer, the layout and zoom,
        // the lenses, the margin notes, navigation, AI on a selection and the Swift entry points.
        // ============================================================================
        /** @type {any} */
        const mvCodePage = {
            win: /** @type {any} */ (window),
            // Text size at 100%: the editor's font slider (markview-edit.js), 13 px by default.
            baseSize: 13,
            codeSize: 13,
            notesState: null,         // last payload from Swift
            pendingLens: null,        // a filter just created here becomes the lens
            notesHidden: false,
            marked: [],               // sections with a lens level: {start, end, level, title}
            layoutQueued: false,
            viewer: null,
            codeViewer: null,
            mdViewer: null,
            loading: null,
            docPending: false,        // a setCodeContent is waiting for the bundle
            editing: false,
            currentFile: null,        // name of the file in the viewer (setCodeContent)
            auditState: null,         // the Audit's problems in this file (setCodeAudit), or null when it has none
        };

        (function(page) {
            const container = document.getElementById('code-container');
            page.container = container;
            page.find = function(root, selector) { return /** @type {any} */ (root.querySelector(selector)); };
            page.element = function(tag, className, text) {
                const el = /** @type {any} */ (document.createElement(tag));
                if (className) el.className = className;
                if (text !== undefined) el.textContent = text;
                return el;
            };

            function codeButton(parent, className, text, title) {
                const button = page.element('button', className, text);
                if (title !== undefined) button.title = title;
                parent.appendChild(button);
                return button;
            }

            // Code on the left, AI margin notes on the right.
            function buildMainButtons(main) {
                page.explainButton = codeButton(main, 'code-explain-btn', '✦ Explain', 'Explain this file section by section (AI)');
                // The Audit's problems in this file (Project Audit, REQ-014): shown while the file has any.
                page.auditButton = codeButton(main, 'code-audit-btn');
                page.auditButton.hidden = true;
                // Source files open read-only: Edit lets the person type (⌘S saves, like a document).
                page.editButton = codeButton(main, 'code-edit-btn', '✎ Edit', 'Edit this file (⌘S saves it)');
                page.editButton.hidden = true;
                // A file opened with its notes: the way back to its dedicated viewer.
                page.documentButton = codeButton(main, 'code-document-btn', '← Document', 'Back to the formatted document (editable)');
                page.documentButton.hidden = true;
            }

            // In the markdown document itself: open the same notes as for code.
            function buildDocumentExplainButtons() {
                const docExplainButton = codeButton(DOM.previewPane, 'code-explain-btn doc-explain-btn', '✦ Explain',
                    'Explain this file section by section, with importance, freshness and filters');
                page.docExplainButton = docExplainButton;
                page.win.explainCurrentFile = function() {
                    page.notesHidden = false;
                    page.post('notesView', { show: true, explain: true });
                };
                const sourceExplainButton = /** @type {any} */ (docExplainButton.cloneNode(true));
                sourceExplainButton.classList.remove('doc-explain-btn');
                DOM.editorPane.appendChild(sourceExplainButton);
                sourceExplainButton.addEventListener('click', function() { page.win.explainCurrentFile(); });
            }

            // Zoom: shrink the code (down to a minimap) while the notes compact but stay readable.
            function buildZoomBar(main) {
                const zoomBar = page.element('div', 'code-zoom');
                zoomBar.innerHTML = '<button data-z="out" title="Zoom out">−</button><span class="code-zoom-level">100%</span>'
                    + '<button data-z="in" title="Zoom in">+</button><button data-z="fit" title="Fit the whole file">Fit file</button>'
                    + '<button data-z="reset" title="Actual size">1:1</button>';
                main.appendChild(zoomBar);
                page.zoomBar = zoomBar;
            }

            // Lens levels drawn on the code itself: tinted or dimmed line bands, and a
            // whole-file heat strip along the right edge (click to jump).
            function buildBands(main) {
                page.bands = page.element('div', 'code-bands');
                page.bands.innerHTML = '<div class="code-bands-track"></div>';
                page.bandsTrack = page.bands.firstChild;
                page.heat = page.element('div', 'code-heat');
                page.heat.innerHTML = '<div class="code-heat-view"></div>';
                page.heatView = page.heat.firstChild;
                main.appendChild(page.bands);
                main.appendChild(page.heat);
            }

            function readTextSize() {
                try { page.baseSize = parseFloat(localStorage.getItem('markview-font-size')) || 13; } catch (e) {
                    console.warn('[code] the saved text size was not read:', e.name);
                }
                page.codeSize = page.baseSize;
                container.style.setProperty('--mv-code-size', page.codeSize + 'px');
            }

            function buildNotes() {
                const notes = page.element('aside', 'code-notes');
                notes.hidden = true;
                notes.innerHTML = '<div class="code-notes-head"><select class="code-lens" title="What the notes show"></select>'
                    + '<span class="code-notes-status"></span>'
                    + '<button class="code-notes-info" title="">ⓘ</button>'
                    + '<button class="code-notes-redo" title="Explain again">↻</button>'
                    + '<button class="code-notes-close" title="Hide notes">✕</button></div>'
                    + '<form class="temp-filter code-temp-filter" title="A one-off AI filter: applied now, not saved">'
                    + '<input placeholder="⚡ Quick AI filter, e.g. payment flow"><button type="button" hidden title="Clear">✕</button></form>'
                    + '<div class="code-notes-legend"></div>'
                    + '<form class="code-new-filter" hidden><input placeholder="Topic or question, e.g. payment flow">'
                    + '<button type="submit">Add</button></form>'
                    + '<div class="code-notes-viewport"><div class="code-notes-track"></div></div>';
                page.notes = notes;
            }

            // Drag the notes' left edge to resize them; double-click restores the default width.
            function mountNotes(main) {
                const notes = page.notes;
                container.appendChild(main);
                container.appendChild(notes);
                const resizer = page.element('div', 'code-notes-resizer');
                notes.appendChild(resizer);
                page.win.MVPanels.resizable({ handle: resizer, panel: notes, host: container, key: 'markview-code-notes-width',
                                              width: 320, onResize: function() { page.queueLayout(); } });
                page.lens = page.find(notes, '.code-lens');
                page.track = page.find(notes, '.code-notes-track');
                page.notesStatus = page.find(notes, '.code-notes-status');
                page.info = page.find(notes, '.code-notes-info');
                page.viewport = page.find(notes, '.code-notes-viewport');
                page.legend = page.find(notes, '.code-notes-legend');
            }

            const main = page.element('div', 'code-main');
            page.main = main;
            buildMainButtons(main);
            buildDocumentExplainButtons();
            buildZoomBar(main);
            buildBands(main);
            readTextSize();
            buildNotes();
            mountNotes(main);

            page.post = function(action, fields) {
                sendToSwift('code', Object.assign({ action: action }, fields || {}));
            };

            /** The element that scrolls in the current viewer. */
            page.scrollerEl = function() {
                const viewer = page.viewer;
                return viewer && viewer.scrollerEl ? viewer.scrollerEl() : page.find(main, '.cm-scroller');
            };

            page.loadBundle = function() {
                if (page.win.MVCode) return Promise.resolve();
                if (page.loading) return page.loading;
                page.loading = new Promise(function(resolve, reject) {
                    const script = document.createElement('script');
                    script.src = 'vendor/js/codemirror.bundle.js';
                    script.onload = function() { resolve(); };
                    script.onerror = function() { page.loading = null; reject(new Error('codemirror.bundle.js failed to load')); };
                    document.head.appendChild(script);
                });
                return page.loading;
            };
            Object.assign(window, { MVLoadCode: page.loadBundle });

            page.isDark = function() {
                return document.documentElement.getAttribute('data-theme') === 'dark';
            };

            page.enterCodeView = function(language) {
                if (typeof leaveInsightView === 'function') leaveInsightView();
                if (typeof page.win.leaveCanvasView === 'function') page.win.leaveCanvasView();
                state.mode = 'code';
                state.fileType = 'code';
                DOM.editorPane.style.display = 'none';
                DOM.previewPane.style.display = 'none';
                document.getElementById('wysiwyg-toolbar').style.display = 'none';
                document.body.classList.add('code-mode');
                container.classList.add('visible');
                DOM.statusMode.textContent = language ? language.toUpperCase() : 'TEXT';
            };

            // Edit mode: the code viewer takes typing and reports every change. The margin notes and
            // lens bands belong to the text as it was explained, so editing closes them.
            page.setEditing = function(on) {
                const was = page.editing;
                const codeViewer = page.codeViewer;
                const editing = !!on && !!codeViewer && page.viewer === codeViewer;
                page.editing = editing;
                if (codeViewer && codeViewer.isEditable && codeViewer.isEditable() !== editing) codeViewer.setEditable(editing);
                showEditing(editing);
                if (editing) { page.notesState = null; page.renderNotes(); page.explainButton.hidden = true; }
                else if (was) page.renderNotes();
            };

            function showEditing(editing) {
                page.editButton.textContent = editing ? '✓ Done' : '✎ Edit';
                page.editButton.title = editing ? 'Stop editing (the changes stay in the tab until ⌘S)' : 'Edit this file (⌘S saves it)';
                main.classList.toggle('code-editing', editing);
            }
            page.editButton.addEventListener('click', function() { page.setEditing(!page.editing); });

            page.win.leaveCodeView = function() {
                if (!container.classList.contains('visible')) return;
                page.setEditing(false);
                if (page.win.closeCodeFloating) page.win.closeCodeFloating();
                container.classList.remove('visible');
                document.body.classList.remove('code-mode');
                document.getElementById('wysiwyg-toolbar').style.display = '';
            };
        })(mvCodePage);
