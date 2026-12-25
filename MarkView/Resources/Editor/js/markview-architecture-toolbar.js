        // X-Ray tab, the last script: entry points (window.showArchitecture and friends), analysis progress, the details
        // panel and the event wiring. The toolbar's controls are drawn by markview-architecture-controls.js.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                askHistory, autoExpand, buildFullPRView, buildPRView, container, currentFilter, currentView, el,
                ensureCy, formatCount, hideCodeSequence, indexView, isAIFilter, isHidden, isOperationRunning, isSearch,
                loadLibraries, localDay, post, render, renderDeployButton, renderDetails, renderEmpty, renderHistory,
                renderNewFilterForm, renderToolbar, restyle, showCodeSequence, stateKey, stylesheet, ui, visibleOperations
            } = A;
            Object.assign(A, { askBook, setDetailsHidden });

            // ------------------------------------------------------------ lifecycle

            function enter() {
                if (typeof leaveInsightView === 'function') leaveInsightView();
                if (typeof window.leaveCanvasView === 'function') window.leaveCanvasView();
                if (typeof window.leaveCodeView === 'function') window.leaveCodeView();
                state.mode = 'architecture';
                DOM.editorPane.style.display = 'none';
                DOM.previewPane.style.display = 'none';
                document.getElementById('wysiwyg-toolbar').style.display = 'none';
                document.body.classList.add('arch-mode');
                container.classList.add('visible');
                if (DOM.statusMode) DOM.statusMode.textContent = 'X-RAY';
            }

            /** Expand the path down to `id` and zoom to it (used for "reveal module"). */
            window.architectureFocus = function(id, viewId) {
                if (viewId && viewId !== 'docs') A.closeReader();
                if (viewId && viewId !== ui.view) { ui.view = viewId; ui.graphKey = null; }
                if (viewId) { ui.viewChosen = true; renderToolbar(); }
                ui.drill[stateKey()] = null;
                const view = currentView(); if (!view) return false;
                const idx = indexView(view);
                id = idx.promoted.get(id) || id;
                let node = idx.byId.get(id); if (!node) return false;
                if (ui.view === 'code' && isHidden(node, idx)) {
                    ui.codeHidden.clear(); ui.codeFilterInitialized = true; renderToolbar();
                }
                const expanded = ui.expanded[stateKey()];
                if ((idx.children.get(id) || []).length) expanded.add(id);
                let parent = node.parent != null ? idx.byId.get(node.parent) : null;
                while (parent) { expanded.add(parent.id); parent = parent.parent != null ? idx.byId.get(parent.parent) : null; }
                ui.focus[stateKey()] = (idx.children.get(id) || []).length ? id : node.parent;
                ui.selected = id;
                render(id);
                return true;
            };

            window.leaveArchitectureView = function() {
                if (A.organism) A.organism.hide();
                if (!container.classList.contains('visible')) return;
                container.classList.remove('visible');
                document.body.classList.remove('arch-mode');
                document.getElementById('wysiwyg-toolbar').style.display = '';
            };

            /** Another X-Ray (the project's or a folder's) in the same web view: start fresh. */
            function resetForRoot(root) {
                if (A.process) A.process.reset();
                if (A.organism) A.organism.reset();
                ui.bookMap = false;
                ui.bookPage = 0;
                ui.root = root;
                ui.codeFilterInitialized = false; ui.codeHidden.clear();
                ui.codeQuestions = {}; ui.codeAwaitingScope = null; ui.selectedEdge = null; hideCodeSequence();
                ui.operations = null;
                Object.keys(ui.expanded).forEach(function(k) { ui.expanded[k].clear(); });
                Object.keys(ui.focus).forEach(function(k) { ui.focus[k] = null; });
                ui.restoreViewport = {};
                for (const key of ['code', 'logical']) {
                    ui.drill[key] = null;
                    try {
                        const record = JSON.parse(localStorage.getItem('markview-xray:' + root + ':' + key) || 'null');
                        if (!record || !Array.isArray(record.expanded)) continue;
                        // Discard bloated expanded sets saved by earlier ungrouped logical snapshots.
                        if (key === 'logical' && record.expanded.length > 80) continue;
                        ui.expanded[key] = new Set(record.expanded);
                        ui.focus[key] = record.focus;
                        ui.drill[key] = record.drill;
                        if (Number.isFinite(record.viewport?.zoom)) ui.restoreViewport[key] = record.viewport;
                    } catch (error) { console.warn('X-Ray navigation could not be restored', error); }
                }
                ui.prExpandedFor = null;
                ui.selected = null;
                ui.graphKey = null;
                ui.ratingRequested.clear();
                ui.describeRequested.clear();
                ui.userNavigated = false;
            }

            /** The full map opens the parts the change touches, once per change, so that every changed file is a node on
             *  screen; what the person opens or closes afterwards stays as it is. */
            function openChangedParts(pr) {
                // Once per change: the same source with other files (a reload of the local changes) or on another view opens again.
                if (!pr) return;
                const key = ui.prFull.id + '|' + pr.source.id + '|' + pr.files.map(function(f) { return f.path; }).join('\n');
                if (ui.prExpandedFor === key) return;
                ui.prExpandedFor = key;
                const byId = new Map(ui.prFull.nodes.map(function(n) { return [n.id, n]; }));
                const prefix = ui.prFull.id === 'logical' ? 'l:f:' : 'm:';
                pr.files.forEach(function(f) {
                    for (let n = byId.get(prefix + f.path); n && n.parent != null; n = byId.get(n.parent)) ui.expanded[stateKey()].add(n.parent);
                });
            }

            window.showArchitecture = function(payload) {
                A.beginSnapshot();
                if (A.process) A.process.beginSnapshot();
                if (A.organism) A.organism.beginSnapshot();
                enter();
                if (payload && !payload.processState && ui.payload && payload.root === ui.payload.root) {
                    payload.processState = ui.payload.processState;
                }
                if (payload && !payload.organismState && ui.payload && payload.root === ui.payload.root) {
                    payload.organismState = ui.payload.organismState;
                }
                ui.payload = payload || {};
                if ((ui.payload.root || null) !== ui.root) resetForRoot(ui.payload.root || null);
                // The PR X-Ray tab shows the change inside the X-Ray: on the focused map (the parts it touches, with the
                // context they need) or on the full map (the whole X-Ray, the change marked). The overlay starts as the
                // change's own colours; the person may pick another, and the marks of the change stay.
                if (ui.payload.mode === 'pr') {
                    if (!ui.prTab) { ui.prTab = true; ui.overlay = 'pr'; ui.selected = null; ui.selectedEdge = null; }
                    ui.prView = buildPRView(ui.payload.snapshot, ui.payload.pr);
                    ui.prFull = ui.prMap === 'full' ? buildFullPRView(ui.payload.snapshot, ui.payload.pr) : null;
                    ui.view = ui.prFull ? ui.prFull.id : 'pr';
                    if (ui.prFull) openChangedParts(ui.payload.pr);
                    else if (ui.prView) ui.prView.nodes.forEach(function(n) {
                        if (ui.prView.nodes.some(function(k) { return k.parent === n.id; })) ui.expanded.pr.add(n.id);
                    });
                } else if (ui.view === 'pr' || ui.prTab) {
                    ui.prTab = false;
                    ui.prFull = null;
                    ui.selected = null; ui.selectedEdge = null;
                    ui.view = 'logical';
                    ui.overlay = 'none';
                }
                A.development.adopt();
                renderToolbar();
                renderProgress();
                el.crumbs.hidden = ui.view === 'process' || ui.view === 'organism' || ui.view === 'living';
                el.legend.hidden = ui.view === 'process' || ui.view === 'organism' || ui.view === 'living';
                A.closeReader();
                if (A.living && ui.view !== 'living') A.living.hide();
                if (ui.view === 'living' && A.living) { if (A.process) A.process.hide(); if (A.organism) A.organism.hide(); A.living.show(ui.payload.root); return; }
                if (ui.view === 'process' && A.process) { if (A.organism) A.organism.hide(); A.process.render(ui.payload); return; }
                if (ui.view === 'organism' && A.organism) { if (A.process) A.process.hide(); A.organism.render(ui.payload); return; }
                if (A.process) A.process.hide();
                if (A.organism) A.organism.hide();
                renderDetails();
                const snap = ui.payload.snapshot;
                if (ui.view === 'docs' && !ui.prTab && snap && !ui.bookMap && ui.overlay === 'none') {
                    A.openReader(snap);
                    return;
                }
                const traces = snap && snap.codeSequences || [];
                if (ui.view === 'code' && ui.codeAwaitingScope && !ui.payload.busy && traces.map(function(s) { return s.createdAt; }).join('|') !== ui.codePreviousTime) {
                    const latest = traces.length - 1;
                    if (latest >= 0 && traces[latest].scope === ui.codeAwaitingScope) { showCodeSequence(latest); ui.codeAwaitingScope = null; }
                }
                if (!snap) {
                    if (A.cy) A.cy.elements().remove();
                    return;
                }
                if (!ui.viewChosen && snap.views.some(function(v) { return v.id === 'code' && v.nodes.some(function(n) { return n.kind === 'file'; }); })) {
                    ui.view = 'code'; renderToolbar(); renderDetails();
                }
                // No logical grouping yet: show the Structure view until the analysis lands.
                if (!ui.viewChosen && ui.view === 'logical' && !snap.views.some(function(v) { return v.id === 'logical'; })) {
                    ui.view = 'modules';
                    ui.graphKey = null;
                    renderToolbar();
                }
                if (ui.view === 'code' && !ui.codeFilterInitialized) {
                    const view = currentView();
                    const files = view ? view.nodes.filter(function(n) { return n.kind === 'file'; }) : [];
                    if (files.length) {
                        const defaults = ['tests'];
                        // A tests-only folder is still a code project: show it rather than an empty map.
                        const product = files.some(function(n) { return !(n.tags || []).some(function(t) { return defaults.indexOf(t) >= 0; }); });
                        ui.codeHidden = new Set(product ? defaults : []);
                        ui.codeFilterInitialized = true;
                        renderToolbar();
                    }
                }
                loadLibraries().then(function() {
                    if (ui.view === 'process' || ui.view === 'organism' || ui.view === 'living' || snap !== ui.payload.snapshot) return;
                    ensureCy();
                    // The structure grows live during an analysis: redraw when it changes.
                    const shape = (snap.components || []).map(function(c) { return c.id + '<' + c.parent; }).join(',')
                        + '|' + (snap.codeModel ? JSON.stringify(snap.codeModel) : '')
                        + '|' + Object.keys(snap.assignments || {}).length
                        + '|' + snap.views.map(function(v) { return v.id + ':' + v.nodes.length; }).join(',');
                    const pr = ui.payload.pr;
                    const prShape = ui.prTab && pr ? '|' + pr.source.id + ':' + pr.files.length + ':' + (pr.dependencies || []).length + ':' + !!pr.analysis
                        // Changes inside files arrive later (the AI's explanation).
                        + ':' + pr.files.map(function(f) { return (f.changes || []).length + (f.changeSummary ? 'e' : ''); }).join(',') : '';
                    const key = ui.view + '|' + snap.scannedAt + '|' + (snap.enrichedAt || '') + '|' + shape + prShape;
                    if (A.readerVisible()) return;
                    if (key !== ui.graphKey) autoExpand(snap);
                    if (key !== ui.graphKey) { ui.graphKey = key; render(); } else { restyle(); renderToolbar(); }
                }).catch(function(error) {
                    el.status.textContent = 'Architecture view failed to load: ' + error.message;
                    el.status.className = 'arch-error';
                });
            };

            el.views.forEach(function(b) {
                b.addEventListener('click', function() {
                    hideCodeSequence();
                    const next = b.getAttribute('data-arch-view');
                    if (next === 'process' && ui.view !== next && A.process) {
                        const view = (ui.view === 'code' || ui.view === 'logical') && currentView();
                        const node = view && indexView(view).byId.get(ui.selected || ui.focus[stateKey()]);
                        A.process.setTarget(ui.view, node);
                    }
                    ui.view = next;
                    ui.viewChosen = true;
                    ui.selectedEdge = null;
                    ui.selected = null;
                    if (ui.view === 'deployment' && !isSearch(currentFilter())) ui.overlay = 'none';
                    ui.graphKey = null;
                    window.showArchitecture(ui.payload);
                });
            });
            el.deploy.addEventListener('click', function() {
                const deploys = visibleOperations().filter(function(o) { return o.kind === 'deploy'; });
                if (deploys.length === 1) {
                    const operation = deploys[0];
                    post(isOperationRunning(operation) ? 'operationOpen' : 'operationRun', { id: operation.id });
                } else if (deploys.length > 1) {
                    el.deployPicker.hidden = !el.deployPicker.hidden;
                    if (!el.deployPicker.hidden) el.deployPicker.focus();
                }
            });
            el.deployPicker.addEventListener('change', function() {
                const operation = visibleOperations().find(function(o) { return o.id === el.deployPicker.value; });
                if (!operation) return;
                post(isOperationRunning(operation) ? 'operationOpen' : 'operationRun', { id: operation.id });
                el.deployPicker.value = '';
                el.deployPicker.hidden = true;
            });
            el.overlay.addEventListener('change', function() {
                if (el.overlay.value === '__new__') { el.overlay.value = ui.overlay; renderNewFilterForm(); return; }
                ui.overlay = el.overlay.value;
                if (ui.overlay === 'pr') post('refreshPRSources');
                renderToolbar();
                // AI filters request ratings while building elements.
                if (ui.onlyFlagged || isAIFilter()) render(); else restyle();
            });
            el.prSource.addEventListener('change', function() {
                // In the PR X-Ray a new change is loaded and analysed; elsewhere it is only shown.
                // A comparison with an earlier commit can span months of work: it is shown, and analysed when asked.
                if (ui.payload && ui.payload.mode === 'pr' && el.prSource.value.indexOf('at:') !== 0) post('openPRXRay', { source: el.prSource.value });
                else post('showPR', { source: el.prSource.value });
            });
            Array.prototype.forEach.call(el.prMap.querySelectorAll('[data-arch-pr-map]'), function(b) {
                b.addEventListener('click', function() {
                    ui.prMap = b.getAttribute('data-arch-pr-map');
                    ui.selected = null;
                    ui.selectedEdge = null;
                    ui.graphKey = null;
                    window.showArchitecture(ui.payload);
                });
            });
            el.prDate.addEventListener('click', function() {
                ui.historyOpen = !ui.historyOpen;
                if (ui.historyOpen) {
                    const today = localDay(new Date());
                    el.historyDay.max = today;
                    if (!el.historyDay.value) el.historyDay.value = today;
                    askHistory();
                } else renderHistory();
            });
            el.historyDay.addEventListener('change', askHistory);
            el.history.addEventListener('keydown', function(e) {
                if (e.key === 'Escape') { ui.historyOpen = false; renderHistory(); }
            });
            el.prOpen.addEventListener('click', function() {
                const current = ui.payload && ui.payload.pr ? ui.payload.pr.source.id : '';
                post('openPRXRay', { source: current });
            });
            el.analyzePR.addEventListener('click', function() {
                const pr = ui.payload && ui.payload.pr;
                // "Analyze again": a new answer, not the cached one.
                post('analyzePR', { again: !!(pr && pr.analysis) });
            });
            el.prNumber.addEventListener('submit', function(e) {
                e.preventDefault();
                const text = el.prNumber.querySelector('input').value.trim();
                if (text) post('openPRNumber', { text: text });
                el.prNumber.querySelector('input').value = '';
            });
            el.flagged.addEventListener('change', function() { ui.onlyFlagged = el.flagged.checked; render(); });
            el.hide.addEventListener('change', function() {
                const hidden = new Set(el.hide.value ? el.hide.value.split(',') : []);
                if (ui.view === 'code') { ui.codeHidden = hidden; ui.codeFilterInitialized = true; } else ui.hidden = hidden;
                render();
            });

            // ------------------------------------------------------------ analysis progress

            let progressTimer = null;
            function clock(seconds) {
                seconds = Math.max(0, Math.round(seconds));
                return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0');
            }

            function stepClass(i, p, counted) {
                if (i < p.step) return 'done';
                if (i !== p.step) return '';
                return counted ? 'counted' : 'now';
            }

            function renderProgressSteps(p) {
                const steps = el.progress.querySelector('.arch-progress-steps');
                steps.textContent = '';
                if (Array.isArray(p.stages) && p.stages.length) {
                    steps.classList.add('has-stages');
                    p.stages.forEach(function(stage) {
                        const chip = document.createElement('span');
                        const status = stage.status || 'pending';
                        const activeCounted = status === 'active' && p.total > 0;
                        chip.className = 'arch-stage arch-stage-' + status + (activeCounted ? ' counted' : '');
                        chip.setAttribute('data-stage-id', stage.id || '');
                        chip.setAttribute('data-stage-status', status);
                        if (activeCounted) {
                            const fill = document.createElement('b');
                            fill.style.width = Math.min(100, 100 * p.done / p.total) + '%';
                            chip.appendChild(fill);
                        }
                        const mark = status === 'completed' ? '✓ ' : (status === 'active' ? '● ' : (status === 'skipped' ? '– ' : '○ '));
                        const label = document.createElement('em');
                        label.textContent = mark + stage.title;
                        chip.appendChild(label);
                        steps.appendChild(chip);
                    });
                    return;
                }
                steps.classList.remove('has-stages');
                for (let i = 1; i <= p.steps; i++) {
                    const s = document.createElement('span');
                    // A step with countable work fills in; otherwise it pulses.
                    const counted = i === p.step && p.total > 0;
                    s.className = stepClass(i, p, counted);
                    if (counted) {
                        const fill = document.createElement('b');
                        fill.style.width = Math.min(100, 100 * p.done / p.total) + '%';
                        s.appendChild(fill);
                    }
                    steps.appendChild(s);
                }
            }

            function fallbackProgress() {
                const auto = ui.payload && ui.payload.automaticState;
                if (!auto || (auto.kind !== 'scanning' && auto.kind !== 'analyzing')) return null;
                const activeTitle = auto.kind === 'scanning' ? 'Scanning the project' : (auto.step || 'Analyzing architecture');
                const activeId = auto.kind === 'scanning' ? 'scan'
                    : (activeTitle.toLowerCase().includes('code') ? 'code'
                        : (activeTitle.toLowerCase().includes('capabilit') || activeTitle.toLowerCase().includes('organ') ? 'functional'
                            : (activeTitle.toLowerCase().includes('scenario') ? 'scenarios'
                                : (activeTitle.toLowerCase().includes('deploy') ? 'deployment' : 'code'))));
                const order = [
                    { id: 'scan', title: 'Source scan' },
                    { id: 'code', title: 'Code architecture' },
                    { id: 'functional', title: 'Functional mapping' },
                    { id: 'scenarios', title: 'Scenarios' },
                    { id: 'deployment', title: 'Deployment' }
                ];
                const idx = Math.max(0, order.findIndex(function(s) { return s.id === activeId; }));
                const stages = order.map(function(s, i) {
                    return { id: s.id, title: s.title, status: i < idx ? 'completed' : (i === idx ? 'active' : 'pending') };
                });
                return { step: idx + 1, steps: order.length, title: activeTitle, current: 'Working…', stages: stages, fallback: true };
            }

            function progressTitle(p) {
                return (p.steps > 1 ? 'Step ' + p.step + ' of ' + p.steps + ': ' : '') + p.title + (p.scope ? ' · ' + p.scope : '')
                    + (p.assistant ? ' — ' + p.assistant : '');
            }

            function countLabel(n, one, many) { return n + (n === 1 ? one : many); }

            function progressStats(p) {
                if (p.fallback || !p.stepStartedAt) return [];
                const now = Date.now();
                const stats = [clock((now - Date.parse(p.stepStartedAt)) / 1000)
                    + (p.steps > 1 ? ' (total ' + clock((now - Date.parse(p.startedAt)) / 1000) + ')' : '')];
                if (p.total > 0) stats.unshift(formatCount(p.done) + ' of ' + formatCount(p.total) + (p.unit ? ' ' + p.unit : ''));
                if (p.filesRead) stats.push(countLabel(p.filesRead, ' file read', ' files read'));
                if (p.searches) stats.push(countLabel(p.searches, ' search', ' searches'));
                if (p.answerChars) stats.push('result ' + formatCount(p.answerChars) + ' chars');
                return stats;
            }

            function renderProgress() {
                const p = ui.progress || fallbackProgress();
                el.progress.hidden = !p;
                if (!p) { clearInterval(progressTimer); progressTimer = null; return; }
                renderProgressSteps(p);
                el.progress.querySelector('.arch-progress-title').textContent = progressTitle(p);
                el.progress.querySelector('.arch-progress-stats').textContent = progressStats(p).join(' · ');
                el.progress.querySelector('.arch-progress-current').textContent = p.current || (p.assistant ? 'Waiting for the assistant…' : 'Working…');
                if (!p.fallback && !progressTimer) progressTimer = setInterval(renderProgress, 1000);
                else if (p.fallback && progressTimer) { clearInterval(progressTimer); progressTimer = null; }
            }

            /** Swift → JS: live analysis progress, or null when no analysis runs. */
            window.setArchitectureProgress = function(progress) {
                const stepChanged = !ui.progress || !progress || ui.progress.step !== progress.step;
                if (!ui.progress && progress && progress.steps > 1) ui.userNavigated = false;   // a new analysis
                ui.progress = progress || null;
                renderProgress();
                renderToolbar();
                if (stepChanged) renderEmpty();
            };

            window.setProjectOperations = function(value) {
                ui.operations = value || null;
                renderDeployButton();
                renderDetails();
            };

            el.stop.addEventListener('click', function() { el.stop.disabled = true; post('cancelAnalysis'); setTimeout(function() { el.stop.disabled = false; }, 1500); });
            // Details panel: drag its left edge to resize, "Details" in the toolbar to hide it.
            const archMain = el.details.parentElement;
            window.MVPanels.resizable({ handle: el.detailsResizer, panel: el.details, host: archMain, key: 'markview-xray-details-width',
                                        width: 280, reserve: 320, onResize: function() { if (A.cy) A.cy.resize(); } });
            function setDetailsHidden(hidden, save) {
                el.details.hidden = el.detailsResizer.hidden = hidden;
                el.detailsToggle.classList.toggle('on', !hidden);
                if (save) {
                    try {
                        localStorage.setItem('markview-xray-details-hidden', hidden ? '1' : '');
                    } catch (e) {
                        // The panel is shown or hidden as asked; only the choice is forgotten at the next launch.
                        console.warn('X-Ray: the details panel choice was not saved:', e.name);
                    }
                }
                if (A.cy) A.cy.resize();
            }
            const compactDetails = function() {
                const scale = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--ui-scale')) || 1;
                return window.innerWidth < 1100 || scale >= 1.5;
            };
            let detailsUserChoice = false;
            let detailsHidden = compactDetails();
            try {
                const saved = localStorage.getItem('markview-xray-details-hidden');
                if (saved !== null) { detailsHidden = saved === '1'; detailsUserChoice = true; }
            } catch (e) {
                // The window's size decides instead, as on a first launch.
                console.warn('X-Ray: the saved details panel choice could not be read:', e.name);
            }
            setDetailsHidden(detailsHidden, false);
            el.codeTrace.addEventListener('click', function() {
                setDetailsHidden(false, false);
                const input = el.details.querySelector('.arch-code-question');
                if (input) input.focus();
            });
            el.detailsToggle.addEventListener('click', function() {
                detailsUserChoice = true;
                setDetailsHidden(!el.details.hidden, true);
            });
            window.addEventListener('resize', function() {
                if (!detailsUserChoice) setDetailsHidden(compactDetails(), false);
            });

            function askBook(text) {
                ui.pendingTemp = text;
                ui.onlyFlagged = false;
                setDetailsHidden(false, false);
                post('askBook', { question: text });
            }
            el.tempFilter.addEventListener('submit', function(e) {
                e.preventDefault();
                const text = el.tempFilter.querySelector('input').value.trim();
                if (text) { askBook(text); return; }
                ui.pendingTemp = null;
                post('tempFilter', { criterion: '' });
            });
            el.tempFilter.querySelector('button').addEventListener('click', function() {
                el.tempFilter.querySelector('input').value = '';
                ui.pendingTemp = null;
                post('tempFilter', { criterion: '' });
            });

            el.review.addEventListener('click', function() {
                const pr = ui.payload && ui.payload.pr;
                post('reviewPR', { again: !!(pr && pr.reviewed) });
            });
            el.analyze.addEventListener('click', function() { post(ui.view === 'code' ? 'refreshCode' : 'analyze'); });
            el.rescan.addEventListener('click', function() { if (ui.view === 'living') { A.living.refresh(); return; } if (ui.view === 'organism') { post('organismBuild', {}); return; } post('rescan'); });
            el.fit.addEventListener('click', function() { if (ui.view === 'living') { A.living.fit(); return; } if (ui.view === 'process' && A.process) { A.process.fit(); return; } if (ui.view === 'organism' && A.organism) { A.organism.fit(); return; } if (!A.cy) return; if (ui.view === 'code') A.cy.fit(A.cy.elements(), 28); else A.cy.animate({ fit: { eles: A.cy.elements(), padding: 28 }, duration: 240 }); });

            // Other content types take over the editor area.
            ['setContent', 'setStructuredContent', 'setCodeContent'].forEach(function(name) {
                const original = window[name];
                if (typeof original !== 'function') return;
                window[name] = function() {
                    window.leaveArchitectureView();
                    return original.apply(this, arguments);
                };
            });
            const origSetTheme = window.setTheme;
            window.setTheme = function(id, accent, definition) {
                origSetTheme(id, accent, definition);
                if (A.cy) { A.cy.style(stylesheet()); restyle(); }
                if (A.organism && A.organism.setTheme) A.organism.setTheme();
            };
        })(window.MVArchitecture);

