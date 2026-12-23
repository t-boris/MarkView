        // ============================================================================
        // Code viewer: what Swift calls, the controls of the margin notes, and the hand-over between
        // content types. Loaded after the other markview-code-*.js files.
        // ============================================================================
        (function(page) {

            /** Show `text` read-only with syntax highlighting for `language`. */
            page.win.setCodeContent = function(text, language, fileName, returnLabel) {
                if (page.win.closeCodeFloating) page.win.closeCodeFloating();
                if (fileName !== page.currentFile) page.closeAI();
                if (fileName !== page.currentFile) page.auditState = null;
                page.currentFile = fileName || null;
                page.enterCodeView(language);
                prepareButtons(language, returnLabel);
                state.markdown = text;
                page.docPending = true;
                page.notesState = null;
                page.renderNotes();
                // Markdown with notes stays formatted; everything else is code.
                if (language === 'markdown') showMarkdown(text);
                else showCode(text, language);
            };

            function prepareButtons(language, returnLabel) {
                page.documentButton.hidden = !returnLabel && language !== 'markdown';
                page.documentButton.textContent = '← ' + (returnLabel || 'Document');
                page.documentButton.title = 'Back to the file viewer';
                page.setEditing(false);
                page.editButton.hidden = language === 'markdown' || !!returnLabel;
                page.main.classList.toggle('code-md', language === 'markdown');
            }

            // The viewer shows its document: go to the line that was asked for while it loaded.
            function documentShown() {
                page.docPending = false;
                if (page.win.pendingCodeLine) {
                    const target = page.win.pendingCodeLine;
                    page.win.pendingCodeLine = null;
                    page.viewer.gotoLine(target.line, target.endLine);
                }
            }

            function showMarkdown(text) {
                if (!page.mdViewer) { page.mdViewer = page.createMarkdownViewer(page.main); page.mdViewer.onLayout(page.queueLayout); }
                const mdViewer = page.mdViewer;
                page.viewer = mdViewer;
                mdViewer.element.hidden = false;
                if (page.codeViewer && page.codeViewer.element) page.codeViewer.element.hidden = true;
                mdViewer.setScale(page.codeSize / page.baseSize);
                mdViewer.setDoc(text);
                documentShown();
            }

            function createCodeViewer(text, language) {
                const codeViewer = page.win.MVCode.create(page.main, { doc: text, language: language, dark: page.isDark() });
                page.codeViewer = codeViewer;
                codeViewer.onLayout(page.queueLayout);
                codeViewer.onChange(function(text) {
                    state.markdown = text;
                    sendToSwift('contentChanged', { markdown: text, html: '' });
                });
                codeViewer.element = page.find(page.main, '.cm-editor');
            }

            function showCode(text, language) {
                if (page.mdViewer) page.mdViewer.element.hidden = true;
                page.loadBundle().then(function() {
                    if (!page.codeViewer) {
                        createCodeViewer(text, language);
                    } else {
                        page.codeViewer.setDoc(text, language);
                        page.codeViewer.setTheme(page.isDark());
                    }
                    if (page.codeViewer.element) page.codeViewer.element.hidden = false;
                    page.viewer = page.codeViewer;
                    documentShown();
                }).catch(function(error) {
                    page.container.textContent = 'Code viewer failed to load: ' + error.message;
                });
            }

            /** Select and centre a 1-based line range (queued until the viewer exists). */
            page.win.codeGotoLine = function(line, endLine) {
                if (page.viewer && state.mode === 'code' && !page.docPending) page.viewer.gotoLine(line, endLine);
                else page.win.pendingCodeLine = { line: line, endLine: endLine };
            };

            // ------------------------------------------------------------ margin notes

            const notes = page.notes;
            const lens = page.lens;

            /** Swift → JS: notes for the file in the viewer (CodeExplainStore payload). */
            const tempForm = page.find(notes, '.code-temp-filter');
            const tempInput = page.find(tempForm, 'input');
            const tempClear = page.find(tempForm, 'button');
            let pendingTemp = null;       // a one-off filter just typed here becomes the lens
            let lensBeforeTemp = 'explain';
            tempForm.addEventListener('submit', function(e) {
                e.preventDefault();
                const text = tempInput.value.trim();
                if (lens.value.indexOf('tmp-') !== 0) lensBeforeTemp = lens.value;
                pendingTemp = text || null;
                page.post('tempFilter', { criterion: text });
            });
            tempClear.addEventListener('click', function() {
                tempInput.value = '';
                pendingTemp = null;
                page.post('tempFilter', { criterion: '' });
            });

            // The Audit's problems in the file shown: { places: [{start, end, title, why, kind, level}] }, or none.
            page.win.setCodeAudit = function(payload) {
                page.auditState = payload && payload.places && payload.places.length ? payload : null;
                page.renderNotes();
            };
            page.auditButton.addEventListener('click', function() {
                page.notesHidden = false;
                page.renderLensOptions();
                lens.value = 'audit';
                page.renderNotes();
            });

            function chooseLens(value) {
                page.renderLensOptions();
                lens.value = value;
            }

            // The quick filter's field follows the one-off filter Swift holds.
            function followTempFilter(temp) {
                tempClear.hidden = !temp;
                if (temp && document.activeElement !== tempInput) tempInput.value = temp.criterion;
                if (!temp && lens.value.indexOf('tmp-') === 0) chooseLens(lensBeforeTemp);
                if (pendingTemp && temp && temp.criterion === pendingTemp) { pendingTemp = null; chooseLens(temp.id); }
            }

            function followNewFilter() {
                if (!page.pendingLens || !page.notesState) return;
                const made = (page.notesState.filters || []).find(function(f) { return f.criterion === page.pendingLens; });
                if (made) { page.pendingLens = null; chooseLens(made.id); }
            }

            page.win.setCodeNotes = function(payload) {
                page.notesState = payload || null;
                const temp = ((page.notesState && page.notesState.filters) || []).find(function(f) { return f.id.indexOf('tmp-') === 0; });
                followTempFilter(temp);
                followNewFilter();
                page.renderNotes();
            };

            page.documentButton.addEventListener('click', function() { page.post('notesView', { show: false }); });
            page.docExplainButton.addEventListener('click', function() {
                page.notesHidden = false;
                page.win.explainCurrentFile();
            });
            page.explainButton.addEventListener('click', function() {
                page.notesHidden = false;
                // From the Pull request lens (a file opened from the PR X-Ray): the file's own notes.
                if (lens.value === 'pr') lens.value = 'explain';
                if (page.notesState && page.notesState.explanation) page.renderNotes(); else page.post('explain');
            });
            page.find(notes, '.code-notes-redo').addEventListener('click', function() { page.post('explain'); });
            page.find(notes, '.code-notes-close').addEventListener('click', function() { page.notesHidden = true; page.renderNotes(); });
            const newFilter = page.find(notes, '.code-new-filter');
            const newFilterInput = page.find(newFilter, 'input');
            lens.addEventListener('change', function() {
                if (lens.value === '__new__') {
                    lens.value = 'explain';
                    newFilter.hidden = false;
                    newFilterInput.focus();
                    return;
                }
                page.renderNotes();
            });
            newFilter.addEventListener('submit', function(e) {
                e.preventDefault();
                const text = newFilterInput.value.trim();
                if (!text) return;
                page.post('createFilter', { name: '', criterion: text });
                newFilterInput.value = '';
                newFilter.hidden = true;
                page.pendingLens = text;
            });
            window.addEventListener('resize', page.queueLayout);

            /** Swift → JS: navigation results, history state and AI answers. */
            function showHistoryState(event) {
                page.find(page.navBar, '[data-nav="back"]').disabled = !event.back;
                page.find(page.navBar, '[data-nav="forward"]').disabled = !event.forward;
                page.navBar.classList.toggle('active', !!(event.back || event.forward));
            }

            page.win.onCodeNavEvent = function(event) {
                if (!event) return;
                if (event.type === 'state') showHistoryState(event);
                else if (event.type === 'definitions' || event.type === 'usages') page.showPeek(event);
                else if (event.type === 'answer') page.receiveAnswer(event);
            };

            /** Hide lists, menus and the Ask button (another file or view is shown). */
            page.win.closeCodeFloating = function() {
                page.closeNavigationPopups();
                page.askButton.hidden = true; page.linkHover.hidden = true;
            };

            page.win.codeViewOpenSearch = function() {
                if (page.viewer) page.viewer.openSearch();
            };

            // Other content types take over the editor area.
            const origSetContent = page.win.setContent;
            page.win.setContent = function(markdown) {
                page.win.leaveCodeView();
                origSetContent(markdown);
            };
            const origSetStructured = page.win.setStructuredContent;
            page.win.setStructuredContent = function(content, fileType) {
                page.win.leaveCodeView();
                origSetStructured(content, fileType);
            };
            const origSetTheme = page.win.setTheme;
            page.win.setTheme = function(id, accent, definition) {
                origSetTheme(id, accent, definition);
                if (page.viewer) page.viewer.setTheme(page.isDark());
            };
        })(mvCodePage);
