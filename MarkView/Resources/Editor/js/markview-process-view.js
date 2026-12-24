(function(P, A) {
    if (!A.ready) return;
    const root = document.getElementById('arch-process');
    const main = root && root.parentElement;
    if (!root || !main) return;
    const form = P.element('form', 'process-question');
    const question = P.element('textarea'); question.rows = 2; question.maxLength = 4000;
    question.setAttribute('aria-label', 'Process to trace'); question.placeholder = 'How is a request handled, including parallel work, refusals and retries?';
    const submit = P.button('Trace process', function() { requestTrace(); });
    const stop = P.button('Stop', function() { A.post('cancelAnalysis'); }); stop.hidden = true;
    const picker = P.element('select'); picker.setAttribute('aria-label', 'Saved process');
    const language = P.element('select'); language.setAttribute('aria-label', 'Process language');
    const translate = P.button('Translate map', function() {
        if (current()) A.post('translateProcess', fields({ scenario: current().id }));
    });
    const scopeLabel = P.element('strong');
    const discover = P.button('Find flows', function() { A.post('discoverProcesses', fields({})); });
    const catalog = P.element('div', 'process-flow-list');
    const discovery = P.element('div', 'process-discovery');
    const back = P.button('Back to parent flow', function() {
        const last = scopeHistory.pop();
        if (!last) return;
        remember(); target = last.target; activeID = last.activeID; parent = last.parent;
        selected = last.selected; source = last.source; question.value = last.question; requestedSource = '';
        render(payload);
    });
    discovery.append(back, scopeLabel, discover, language, translate);
    const formActions = P.element('div', 'process-question-actions'); formActions.append(picker, submit, stop);
    form.append(question, formActions);
    const scopeInfo = P.element('details', 'process-scope-info');
    const scopeTitle = P.element('summary', '', 'Process context');
    const takeaway = P.element('p'), omitted = P.element('p');
    scopeInfo.append(scopeTitle, takeaway, omitted);
    const tools = P.element('div', 'process-tools');
    const breadcrumbs = P.element('nav', 'process-breadcrumbs'); breadcrumbs.setAttribute('aria-label', 'Process hierarchy');
    const direction = P.element('select'); direction.setAttribute('aria-label', 'Flow direction');
    [['RIGHT', 'Left to right'], ['DOWN', 'Top to bottom']].forEach(function(item) {
        const option = P.element('option', '', item[1]); option.value = item[0]; direction.append(option);
    });
    const zoomText = P.element('span', 'process-zoom', '100%');
    const controls = P.element('div', 'process-map-controls');
    const zoomOut = P.button('-', function() { surface.zoom(1 / 1.2); }); zoomOut.setAttribute('aria-label', 'Zoom out');
    const zoomIn = P.button('+', function() { surface.zoom(1.2); }); zoomIn.setAttribute('aria-label', 'Zoom in');
    const fit = P.button('Fit', function() { surface.fit(); });
    const actual = P.button('1:1', function() { surface.actualSize(selected); });
    const expand = P.button('Expand map', function() {
        const expanded = root.classList.toggle('process-map-expanded'); expand.textContent = expanded ? 'Compact map' : 'Expand map';
    });
    controls.append(direction, zoomOut, zoomText, zoomIn, fit, actual, expand);
    tools.append(breadcrumbs, controls);
    const context = P.element('div', 'process-context');
    const summary = P.element('span', 'arch-muted');
    const focusLabel = P.element('label', 'arch-check');
    const focus = P.element('input'); focus.type = 'checkbox'; focusLabel.append(focus, document.createTextNode('Only neighboring connections'));
    const openGroup = P.button('Open group', function() { drill(selected); });
    const groupFlows = P.button('Find flows in this group', function() {
        const scenario = current(), group = scenario && P.index(scenario.graph).get(parent);
        if (!group || payload.busy) return;
        scopeHistory.push({ target: target, activeID: activeID, parent: parent, selected: selected, source: source, question: question.value });
        remember(); target = { key: 'process|' + activeID + '|' + parent, view: 'process', node: parent, scenario: activeID, name: group.title };
        activeID = null; parent = null; selected = null; question.value = ''; render(payload);
        A.post('discoverProcesses', fields({}));
    });
    context.append(summary, focusLabel, openGroup, groupFlows);
    const canvas = P.element('div', 'process-map');
    const message = P.element('p', 'process-map-message'); message.setAttribute('role', 'status');
    const returns = P.element('div', 'process-returns');
    const caption = P.element('div', 'process-map-caption');
    const inspectorToggle = P.button('Hide Code + Explain', function() {
        collapsed = !collapsed;
        try { localStorage.setItem('markview-process-inspector-collapsed', collapsed ? '1' : '0'); }
        catch (e) { console.warn('[process] the panel choice was not saved; it holds until the page is closed', e); }
        render(payload);
    });
    let collapsed = false;
    try { collapsed = localStorage.getItem('markview-process-inspector-collapsed') === '1'; }
    catch (e) { console.warn('[process] the saved panel choice was not read; the panel is shown', e); }
    caption.append(P.element('span', 'arch-muted', 'Drag to pan. Pinch or Ctrl+wheel to zoom. Double-click a group to enter.'), inspectorToggle);
    root.append(discovery, catalog, form, scopeInfo, tools, context, message, canvas, returns, caption);
    let target = { key: '', name: 'Project' }, appliedSelection = 0, renderedCatalog = null;
    let payload = {}, project = null, activeID = null, parent = null, selected = null, source = 0;
    let requestedSource = '', savedChoices = '', active = false;
    let renderedKey = '', pendingKey = '', layoutToken = 0;
    const scopeHistory = [];
    const layouts = new Map(), poses = new Map(), scopeSelections = new Map(), pendingLevels = new Set();
    const surface = P.makeViewport(canvas, { select: select, openGroup: drill,
        changed: function(value) { zoomText.textContent = Math.round(value * 100) + '%'; } });
    const panel = P.makePanel(root, { source: function(index) { source = index; requestedSource = ''; render(payload); },
        navigate: navigate, locate: function() { surface.focus(selected); canvas.scrollIntoView({ block: 'nearest' }); },
        open: function(snippet) { A.post('openFile', { path: snippet.path, line: snippet.line, endLine: snippet.requestedEndLine }); },
        setQALink: function(workflowID, stepID, scenarioID) { A.post('setProcessStepQALink', { workflowID: workflowID, stepID: stepID, scenarioID: scenarioID }); },
        removeQALink: function(workflowID, stepID) { A.post('removeProcessStepQALink', { workflowID: workflowID, stepID: stepID }); },
        openQAScenario: function(id) { A.post('openQAScenario', { id: id }); } });

    function scenarios() {
        return (payload.snapshot && payload.snapshot.processGraphs || []).filter(function(item) { return (item.scope || '') === target.key; });
    }
    function fields(extra) {
        if (target.key) { extra.view = target.view; extra.node = target.node; }
        if (target.scenario) extra.withinScenario = target.scenario;
        extra.language = language.value;
        return extra;
    }
    function setTarget(view, node) {
        const next = node && node.kind !== 'root' ? { view: view, node: node.id, key: view + '|' + node.id, name: node.name } : { key: '', name: 'Project' };
        if (next.key !== target.key) { question.value = ''; remember(); activeID = null; }
        target = next; scopeHistory.length = 0;
    }
    function fillLanguages() {
        if (language.options.length) return;
        const options = payload.processLanguages || { document: 'Source language', English: 'English' };
        Object.keys(options).sort().forEach(function(value) {
            const option = P.element('option', '', value === 'document' ? 'Language from code' : options[value]);
            option.value = value; language.append(option);
        });
        language.value = 'document';
    }
    function savedCatalog() {
        return (payload.snapshot && payload.snapshot.processCatalogs || []).find(function(item) {
            return item.scope === target.key && item.language === language.value;
        });
    }
    // Saved flows from an older scan are offered for a recheck until this scan has checked them.
    function discoverLabel(entry) {
        const state = payload.processState || {};
        const checked = state.checkedCatalog === target.key + '|' + language.value && payload.snapshot && state.checkedScan === payload.snapshot.scannedAt;
        return entry && entry.scannedAt !== payload.snapshot.scannedAt && !checked ? 'Recheck saved flows' : 'Find flows';
    }
    function renderCatalog(entry) {
        if (entry === renderedCatalog) return;
        renderedCatalog = entry; catalog.textContent = '';
        if (entry && !entry.flows.length) catalog.append(P.element('span', 'arch-muted', 'No flows found in this scope.'));
        (entry && entry.flows || []).forEach(function(flow) {
            const link = P.button(flow.title, function() { question.value = flow.question; requestTrace(); });
            link.title = flow.question + '\n' + flow.source.path + ':' + flow.source.line;
            catalog.append(link);
        });
    }
    function renderTranslate(busy) {
        translate.hidden = !current() || language.value === 'document' || current().language === language.value;
        translate.disabled = busy;
    }
    function renderDiscovery(busy) {
        fillLanguages();
        back.hidden = !scopeHistory.length;
        groupFlows.hidden = !parent || !current();
        groupFlows.disabled = busy;
        scopeLabel.textContent = 'Flows in ' + target.name;
        discover.disabled = busy || !canTrace();
        renderTranslate(busy);
        const entry = savedCatalog();
        discover.textContent = discoverLabel(entry);
        renderCatalog(entry);
        Array.from(catalog.querySelectorAll('button')).forEach(function(button) { button.disabled = busy; });
    }
    function canTrace() {
        const modules = payload.snapshot && (payload.snapshot.views || []).find(function(view) { return view.id === 'modules'; });
        return !!modules && modules.nodes.some(function(node) { return node.kind === 'file' && node.language !== 'markdown'; });
    }
    function current() { return scenarios().find(function(item) { return item.id === activeID; }) || null; }
    function remember() {
        if (renderedKey) poses.set(renderedKey, surface.pose());
        if (activeID) scopeSelections.set(activeID + '|' + (parent || ''), selected);
    }
    function reset() {
        remember(); project = null; activeID = null; parent = null; selected = null; source = 0;
        requestedSource = ''; savedChoices = ''; appliedSelection = 0; renderedCatalog = null; catalog.textContent = '';
        renderedKey = ''; pendingKey = ''; layoutToken += 1;
        layouts.clear(); poses.clear(); scopeSelections.clear(); pendingLevels.clear(); surface.clear();
    }
    function requestTrace() {
        if (payload.busy || !canTrace() || !question.value.trim()) return;
        A.post('traceProcess', fields({ question: question.value.trim() }));
    }
    function select(id) {
        selected = id; source = 0;
        const scenario = current();
        const key = scenario && P.sourceKey(scenario, { id: id }, 0);
        if (key && ((payload.processState || {}).errors || {})[key]) requestedSource = '';
        render(payload);
    }
    function setScope(next, selection) {
        remember(); parent = next || null; source = 0; requestedSource = ''; pendingKey = ''; layoutToken += 1;
        selected = selection || scopeSelections.get(activeID + '|' + (parent || '')) || null;
        render(payload);
    }
    function drill(id) {
        const scenario = current();
        if (scenario && P.children(scenario.graph, id).length) setScope(id, null);
    }
    function navigate(id) {
        const scenario = current(), node = scenario && P.index(scenario.graph).get(id);
        if (!node) return;
        if ((node.parent || null) !== parent) setScope(node.parent || null, id);
        else { select(id); surface.focus(id); }
    }

    function returnLinks(edges) {
        returns.textContent = '';
        edges.filter(function(edge) { return edge.returnName; }).forEach(function(edge) {
            returns.append(P.button(edge.returnName + ': ' + edge.fullLabel, function() { navigate(edge.from); }, 'process-return-link'));
        });
    }
    function showDrawing(key, known, scenario) {
        if (renderedKey !== key) {
            remember(); surface.setDrawing(known, scenario.graph, poses.get(key), selected); renderedKey = key;
            returnLinks(known.edges);
        }
        message.hidden = true; surface.highlight(selected, focus.checked);
        A.development.markProcess(scenario);
    }
    function layOut(key, scenario, level) {
        pendingKey = key; const ticket = ++layoutToken;
        message.hidden = false; message.textContent = 'Laying out the process...';
        remember(); surface.clear(); renderedKey = ''; returns.textContent = '';
        A.loadELK().then(function() { return P.layout(level, new window['ELK'](), direction.value); }).then(function(drawing) {
            if (ticket !== layoutToken) return;
            layouts.set(key, drawing);
            while (layouts.size > 32) layouts.delete(layouts.keys().next().value);
            pendingKey = '';
            if (active && current() && current().id === scenario.id) draw(scenario, level);
        }).catch(function(error) {
            if (ticket !== layoutToken) return;
            pendingKey = ''; message.hidden = false; message.textContent = 'The process layout could not be drawn: ' + error.message;
        });
    }
    function draw(scenario, level) {
        const key = scenario.id + '|' + scenario.createdAt + '|' + (parent || '') + '|' + direction.value;
        const known = layouts.get(key);
        if (known) showDrawing(key, known, scenario);
        else if (pendingKey !== key) layOut(key, scenario, level);
    }

    // Shows the newest saved process, or the one that was just selected, when the shown one is gone or replaced.
    function adoptScenario(saved) {
        const result = payload.processState || {};
        const requested = result.selectionRevision !== appliedSelection && saved.find(function(item) { return item.id === result.selectedScenario; });
        if (!requested && saved.some(function(item) { return item.id === activeID; })) return;
        if (requested) appliedSelection = result.selectionRevision;
        remember(); const latest = requested || saved[saved.length - 1]; activeID = latest ? latest.id : null;
        parent = null; selected = null; source = 0; requestedSource = '';
        if (latest) question.value = latest.graph.question;
        else { surface.clear(); renderedKey = ''; pendingKey = ''; layoutToken += 1; }
    }
    function renderInspectorToggle(scenario) {
        root.classList.toggle('process-inspector-collapsed', collapsed);
        inspectorToggle.hidden = !scenario;
        inspectorToggle.textContent = collapsed ? 'Show Code + Explain' : 'Hide Code + Explain';
        inspectorToggle.setAttribute('aria-expanded', String(!collapsed));
        inspectorToggle.setAttribute('aria-controls', panel.element.id);
    }
    function renderScopeInfo(scenario) {
        scopeInfo.hidden = !scenario;
        takeaway.textContent = scenario ? scenario.graph.takeaway : '';
        omitted.textContent = scenario && scenario.graph.omitted ? 'Not mapped: ' + scenario.graph.omitted : '';
        omitted.hidden = !omitted.textContent;
    }
    function fillPicker(saved) {
        const version = saved.map(function(item) { return item.id + '|' + item.createdAt; }).join(';');
        if (savedChoices === version) return;
        picker.textContent = ''; savedChoices = version;
        saved.forEach(function(item) { const suffix = item.language && item.language !== 'document' ? ' (' + item.language + ')' : ''; const option = P.element('option', '', item.graph.title + suffix); option.value = item.id; picker.append(option); });
    }
    function renderQuestion(scenario) {
        if (!question.value && scenario) question.value = scenario.graph.question;
        submit.disabled = !!payload.busy || !canTrace() || !question.value.trim();
        submit.title = canTrace() ? 'Open the saved trace or trace this process from the selected source' : 'Scan a project with source files first';
        submit.textContent = 'Trace process';
        stop.hidden = !(payload.processState || {}).tracing;
    }
    function renderProcessCrumb(scenario) {
        breadcrumbs.textContent = '';
        breadcrumbs.append(P.button(scenario ? scenario.graph.title : 'Process', function() {
            const first = scenario && P.ancestors(scenario.graph, parent)[0]; setScope(null, first ? first.id : null);
        }, 'arch-crumb'));
    }
    function renderNoScenario() {
        canvas.hidden = true; returns.textContent = ''; panel.render({ node: null });
        message.hidden = false; message.textContent = canTrace() ? 'Find the main flows in this scope or enter a process to trace.' : 'Scan a project with source files to build a process map.';
        summary.textContent = 'Source interpretation'; openGroup.hidden = true;
    }
    function renderGroupCrumbs(scenario) {
        P.ancestors(scenario.graph, parent).forEach(function(node) {
            breadcrumbs.append(P.element('span', 'arch-muted', '/'), P.button(node.title, function() { setScope(node.id, null); }, 'arch-crumb'));
        });
    }
    // The blocks of the shown level; asked for once when they are not here yet.
    function currentLevel(scenario) {
        const state = payload.processState || {}, key = P.levelKey(scenario, parent);
        const level = (state.levels || {})[key];
        if (level) pendingLevels.delete(key);
        else if (!pendingLevels.has(key)) { pendingLevels.add(key); A.post('processLevel', { scenario: scenario.id, parent: parent }); }
        return level;
    }
    // Keeps the selection on the shown level and returns the selected block.
    function selectedBlock(scenario, level) {
        const byID = P.index(scenario.graph);
        if (level && !level.nodes.some(function(node) { return node.id === selected; })) {
            const first = level.nodes.find(function(node) { return node.kind === 'entry'; }) || level.nodes[0]; selected = first ? first.id : null;
        }
        return byID.get(selected);
    }
    function renderLevelSummary(scenario, level, node) {
        openGroup.hidden = !node || !P.children(scenario.graph, node.id).length;
        openGroup.textContent = node ? 'Open group (' + P.children(scenario.graph, node.id).length + ')' : 'Open group';
        summary.textContent = (P.isStale(scenario, payload.snapshot) ? 'Source changed. ' : '')
            + (level ? level.nodes.length + ' blocks on this level, ' + level.edges.length + ' transitions. ' : '') + 'Source interpretation';
    }
    function renderMap(scenario, level) {
        if (level && level.nodes.length) draw(scenario, level);
        else { remember(); surface.clear(); renderedKey = ''; message.hidden = false; message.textContent = level ? 'This group has no internal steps.' : 'Opening the group...'; }
        surface.highlight(selected, focus.checked);
    }
    function requestSource(scenario, node) {
        if (collapsed || !node || !(node.sources || [])[source]) return;
        const stamp = P.sourceKey(scenario, node, source) + '|' + scenario.createdAt + '|' + payload.snapshot.scannedAt;
        if (requestedSource !== stamp) { requestedSource = stamp; A.post('processSource', { scenario: scenario.id, node: node.id, index: source }); }
    }

    function render(next) {
        payload = next || {}; active = true; root.hidden = false; main.classList.add('process-mode');
        if (project !== payload.root) { reset(); project = payload.root; question.value = ''; }
        const saved = scenarios();
        adoptScenario(saved);
        const scenario = current();
        renderDiscovery(!!payload.busy);
        renderInspectorToggle(scenario);
        renderScopeInfo(scenario);
        fillPicker(saved);
        picker.hidden = saved.length < 2; picker.value = activeID || '';
        renderQuestion(scenario);
        renderProcessCrumb(scenario);
        if (!scenario) { renderNoScenario(); return; }
        canvas.hidden = false;
        renderGroupCrumbs(scenario);
        const level = currentLevel(scenario);
        const node = selectedBlock(scenario, level);
        renderLevelSummary(scenario, level, node);
        renderMap(scenario, level);
        panel.render({ node: collapsed ? null : node, scenario: scenario, payload: payload, level: level, source: source });
        requestSource(scenario, node);
    }

    language.addEventListener('change', function() { render(payload); });
    question.addEventListener('input', function() { submit.disabled = !!payload.busy || !canTrace() || !question.value.trim(); });
    form.addEventListener('submit', function(event) { event.preventDefault(); requestTrace(); });
    picker.addEventListener('change', function() {
        remember(); activeID = picker.value; parent = null; selected = null; source = 0; requestedSource = '';
        const scenario = current(); question.value = scenario ? scenario.graph.question : ''; render(payload);
    });
    direction.addEventListener('change', function() { remember(); render(payload); });
    focus.addEventListener('change', function() { surface.highlight(selected, focus.checked); });
    panel.element.id = 'process-code-explain';
    window['setProcessState'] = function(rootPath, state) {
        if (!A.ui.payload || (A.ui.payload.root || '') !== rootPath) return;
        A.ui.payload.processState = state;
        if (A.ui.view === 'process') render(A.ui.payload);
    };
    Object.assign(A, { process: { beginSnapshot: P.beginSnapshot, setTarget: setTarget, render: render, fit: surface.fit, reset: function() { reset(); setTarget(null, null); },
        hide: function() { active = false; remember(); root.hidden = true; main.classList.remove('process-mode'); },
        ask: function() { question.focus(); } } });
})(window['MVProcess'], window['MVArchitecture']);
