        // X-Ray tab: the details panel: which panel the selection calls for, the overview, and the AI filter menu and form.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                addRow, aiFilters, appendText, changeRow, changeShown, currentFilter, currentView, el, indexView, isBook,
                isSearch, linkButton, overlayApplies, post, renderBookOverview, renderCodeTraces, renderDeleteFilter,
                renderEdgeDetails, renderNodeDetails, renderOperations, renderPRFile, renderPRPanel, renderReport,
                renderSearchAnswer, renderUnderstanding, ui
            } = A;
            Object.assign(A, { renderDetails, renderFilterOptions, renderNewFilterForm });

            function renderDetails() {
                const d = el.details;
                const oldAnswerBody = d.querySelector('.arch-understanding-body');
                const answerScroll = oldAnswerBody ? oldAnswerBody.scrollTop : 0;
                d.textContent = '';
                const answered = renderPrimaryAnswer(d, answerScroll);
                const view = currentView();
                const snap = ui.payload && ui.payload.snapshot;
                if (!view || !snap) {
                    // Operations exist independently of an AI-built deployment map.
                    if (ui.view === 'deployment') renderOperations(d, null);
                    return;
                }
                const panel = { view: view, idx: indexView(view), snap: snap };
                const node = ui.selected ? panel.idx.byId.get(ui.selected) : null;
                if (ui.developmentNode !== ui.selected) { ui.developmentNode = ui.selected; ui.developmentFile = null; }
                // A removed element is only what the Development view says of it.
                if (A.renderDevelopmentPanel(d, node, panel.idx)) return;
                if (ui.view === 'code' || ui.view === 'logical') renderCodeTraces(d, node, view, snap);
                if (node) renderSelectedNode(d, node, panel);
                else renderWithoutNode(d, panel, answered);
            }

            /** The answer of the AI search, kept where it was scrolled to unless it is a new one.
             *  False when the filter on screen has no answer. */
            function renderPrimaryAnswer(d, answerScroll) {
                const filter = currentFilter();
                const understanding = filter && (ui.payload.understandingAnswers || {})[filter.id];
                if (!understanding) return false;
                renderUnderstanding(d, filter, understanding);
                const body = d.querySelector('.arch-understanding-body');
                if (body) body.scrollTop = answerScroll;
                const key = filter.id + ':' + understanding.state;
                if (ui.answerDisplayKey !== key) { d.scrollTop = 0; ui.answerDisplayKey = key; }
                return true;
            }

            /** No box is selected: an arrow, a search answer, the pull request, the Book or the overview. */
            function renderWithoutNode(d, panel, answered) {
                if (ui.selectedEdge && ui.selectedEdge.view === ui.view) { renderEdgeDetails(d, panel.idx, ui.selectedEdge); return; }
                const search = answered ? null : searchAnswer();
                if (search) { renderSearchAnswer(d, currentFilter(), search); return; }
                if (ui.view === 'pr' || ui.prTab) { renderPRPanel(d, panel.snap); return; }
                if (isBook()) { renderBookOverview(d, panel.view, panel.idx, panel.snap); return; }
                renderOverview(d, panel);
            }

            function searchAnswer() {
                if (!isSearch(currentFilter()) || !overlayApplies()) return null;
                return (ui.payload.searchAnswers || {})[currentFilter().id];
            }

            /** A changed file — in the PR X-Ray, or with the Pull request overlay on — shows its
             *  change: what was added and removed, and why. */
            function renderSelectedNode(d, node, panel) {
                if (changeShown() && isChangedFile(node)) renderPRFile(d, node.path);
                else renderNodeDetails(d, node, panel);
            }

            function isChangedFile(node) {
                if (!node.path || node.kind !== 'file' || !ui.payload.pr) return false;
                return ui.payload.pr.files.some(function(f) { return f.path === node.path; });
            }

            function renderOverview(d, panel) {
                const view = panel.view, snap = panel.snap;
                renderOverviewHeading(d, snap);
                renderReport(d, view, panel.idx);
                renderDeleteFilter(d);
                renderScanFacts(d, view, snap);
                if (overlayApplies() && ui.overlay === 'pr' && ui.payload.pr) renderChangeList(d, ui.payload.pr);
                if (ui.view === 'deployment' && !view.nodes.some(function(n) { return n.kind !== 'root'; })) {
                    appendText(d, 'p', '', 'The deployment view is mapped by AI from the project’s build and deploy files. Click Analyze.');
                } else if (ui.view === 'deployment' && !view.nodes.some(function(n) { return n.kind === 'step' || n.kind === 'artifact'; })) {
                    appendText(d, 'p', 'arch-muted', 'This map shows no steps of building or shipping. Click Analyze to map it again.');
                }
                renderOperations(d, null);
                appendText(d, 'p', 'arch-muted', 'Select a box for details. Double-click to zoom in; use the path above to zoom out.');
            }

            function renderOverviewHeading(d, snap) {
                const model = ui.view === 'code' ? snap.codeModel : null;
                const logical = ui.view === 'logical';
                let title = logical && snap.systemName ? snap.systemName : 'Overview';
                if (model) title = model.name;
                appendText(d, 'h4', '', title);
                if (model) appendText(d, 'p', '', model.purpose);
                if (logical && snap.systemPurpose) appendText(d, 'p', '', snap.systemPurpose);
            }

            function renderScanFacts(d, view, snap) {
                const files = view.nodes.filter(function(n) { return n.kind === 'file' || n.kind === 'doc'; }).length;
                addRow(d, ui.view === 'docs' ? 'Documents' : 'Files', files ? String(files) : '');
                addRow(d, 'Connections', String(view.edges.length));
                addRow(d, 'Scanned', snap.scannedAt ? new Date(snap.scannedAt).toLocaleString() : '');
                addRow(d, 'AI analysis', analysisText(snap));
            }

            function analysisText(snap) {
                const analyzedAt = ui.view === 'code' && snap.codeModel ? snap.codeModel.analyzedAt : snap.enrichedAt;
                if (analyzedAt) return new Date(analyzedAt).toLocaleString();
                return snap.codeModel && ui.view === 'code' ? 'available' : 'not run';
            }

            function renderChangeList(d, pr) {
                appendText(d, 'h5', '', pr.source.title);
                addRow(d, 'Changed files', String(pr.files.length));
                if (pr.reviewSummary) appendText(d, 'p', '', pr.reviewSummary);
                pr.files.forEach(function(f) { d.appendChild(changeRow(f)); });
            }

            /** Rebuild the "AI filters" group of the overlay menu from the payload. */
            function renderFilterOptions() {
                const old = el.overlay.querySelector('optgroup[data-ai]');
                if (old) old.remove();
                if (ui.prTab) return;
                const group = document.createElement('optgroup');
                group.label = 'AI filters'; group.setAttribute('data-ai', '1');
                aiFilters().forEach(function(f) {
                    const o = document.createElement('option'); o.value = 'ai:' + f.id; o.textContent = f.name;
                    group.appendChild(o);
                });
                const add = document.createElement('option'); add.value = '__new__'; add.textContent = '＋ New filter…';
                group.appendChild(add);
                el.overlay.appendChild(group);
            }

            function renderNewFilterForm() {
                const d = el.details;
                d.textContent = '';
                appendText(d, 'h4', '', 'New AI filter');
                appendText(d, 'p', 'arch-muted', 'A few words are enough. The AI rates every part against it as you zoom in: strong, moderate, weak or none.');
                const criterion = document.createElement('textarea'); criterion.rows = 3; criterion.style.width = '100%';
                criterion.placeholder = 'A topic or a question, e.g. "payment flow" or "What handles user sessions?"';
                const name = document.createElement('input'); name.placeholder = 'Name (optional)'; name.style.width = '100%';
                const create = document.createElement('button'); create.className = 'arch-btn'; create.textContent = 'Create filter';
                create.onclick = function() {
                    const text = criterion.value.trim();
                    if (!text) return;
                    const label = name.value.trim() || (text.length > 28 ? text.slice(0, 28) + '…' : text);
                    ui.pendingFilterName = label;
                    post('createFilter', { name: label, criterion: text });
                };
                [criterion, name, create].forEach(function(e) { e.style.marginTop = '6px'; d.appendChild(e); });
                criterion.focus();
            }
        })(/** @type {any} */ (window).MVArchitecture);
