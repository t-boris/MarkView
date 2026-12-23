(function(P) {
    function makeHeading(actions) {
        const element = P.element('div', 'process-selection');
        const title = P.element('h3');
        const symbol = P.element('code');
        const locate = P.button('Locate block', actions.locate);
        element.append(title, symbol, locate);
        function show(node) {
            title.textContent = node.title;
            symbol.textContent = node.symbol || '';
            symbol.hidden = !node.symbol;
        }
        return { element: element, show: show };
    }

    // The code excerpt of one block: a highlighting viewer when it loads, plain text otherwise.
    function makeCodeViewer(codeHost) {
        let viewer = null, viewerGeneration = 0, codeStamp = '';
        function showPlain(code) { codeHost.textContent = ''; codeHost.append(P.element('pre', '', code)); }
        function showLoaded(snippet) {
            if (viewer) { viewer.setDoc(snippet.code, snippet.language, snippet.line); return; }
            codeHost.textContent = '';
            viewer = window['MVCode'].create(codeHost, { doc: snippet.code, language: snippet.language,
                startLine: snippet.line, dark: document.documentElement.getAttribute('data-theme') === 'dark' });
        }
        function clear() {
            if (viewer) viewer.setDoc('', '', 1);
            else codeHost.textContent = '';
        }
        function show(snippet, key) {
            const stamp = key + '|' + (snippet ? snippet.path + '|' + snippet.language + '|' + snippet.line + '|' + snippet.code : '');
            if (stamp === codeStamp) return;
            codeStamp = stamp;
            const ticket = ++viewerGeneration;
            if (!snippet) { clear(); return; }
            const loader = window['MVLoadCode'];
            if (!loader) { codeHost.textContent = snippet.code; return; }
            loader().then(function() {
                if (ticket === viewerGeneration) showLoaded(snippet);
            }).catch(function() {
                if (ticket === viewerGeneration) showPlain(snippet.code);
            });
        }
        return { show: show };
    }

    function sourceStatus(context, node, shown) {
        const source = (node.sources || [])[context.source];
        const state = context.payload.processState || {};
        if (shown.error) return shown.error;
        if (shown.stale) return 'Source changed. Refresh the process map to update this explanation.';
        if (!source) return 'This participant has no source excerpt.';
        if (state.loading === shown.key) return shown.snippet ? 'Checking source...' : 'Loading source...';
        return shown.snippet && shown.snippet.truncated ? 'Excerpt shortened. Open the full file to read all cited code.' : 'Read-only source';
    }

    function makeSourceTabs(actions) {
        const element = P.element('div', 'process-sources');
        element.setAttribute('role', 'group'); element.setAttribute('aria-label', 'Source excerpts');
        let tabsStamp = '';
        function addTab(item, i) {
            const label = item.path.split('/').pop() + ':' + item.line;
            const tab = P.button(label, function() { actions.source(i); }, 'process-source-tab');
            tab.title = item.path + ':' + item.line + '-' + item.endLine;
            element.append(tab);
        }
        function show(scenario, node, selected) {
            const nextTabs = scenario.id + '|' + node.id + '|' + JSON.stringify(node.sources || []);
            if (tabsStamp !== nextTabs) {
                tabsStamp = nextTabs; element.textContent = '';
                (node.sources || []).forEach(addTab);
            }
            Array.from(element.children).forEach(function(tab, i) { tab.setAttribute('aria-pressed', String(i === selected)); });
        }
        return { element: element, show: show };
    }

    function sourceRange(source) {
        return source ? source.path + ':' + source.line + '-' + source.endLine : 'External participant';
    }

    // The excerpt the selected source has: none while its request failed.
    function excerptOf(context) {
        const key = P.sourceKey(context.scenario, context.node, context.source), state = context.payload.processState || {};
        const error = (state.errors || {})[key];
        const snippet = error ? null : (state.snippets || {})[key];
        const stale = snippet && snippet.stale || P.isStale(context.scenario, context.payload.snapshot || {});
        return { key: key, error: error, snippet: snippet, stale: stale };
    }

    function makeCodePanel(actions) {
        const element = P.element('section', 'process-code-panel');
        const codeHead = P.element('div', 'process-panel-head');
        let selectedSnippet = null;
        const open = P.button('Open full file', function() {
            if (selectedSnippet) actions.open(selectedSnippet);
        });
        codeHead.append(P.element('h4', '', 'Code excerpt'), open);
        const tabs = makeSourceTabs(actions);
        const path = P.element('div', 'process-source-path');
        const status = P.element('div', 'process-source-status'); status.setAttribute('role', 'status');
        const codeHost = P.element('div', 'process-code-host');
        element.append(codeHead, tabs.element, path, status, codeHost);
        const viewer = makeCodeViewer(codeHost);

        function clear() { selectedSnippet = null; }

        function render(context) {
            const node = context.node, source = (node.sources || [])[context.source];
            const shown = excerptOf(context);
            selectedSnippet = shown.snippet || null;
            open.disabled = !shown.snippet;
            tabs.show(context.scenario, node, context.source);
            path.textContent = sourceRange(source);
            status.classList.toggle('process-warning', !!shown.stale || !!shown.error);
            status.textContent = sourceStatus(context, node, shown);
            viewer.show(shown.snippet, shown.key);
        }

        return { element: element, render: render, clear: clear, showCode: viewer.show };
    }

    function scenarioName(item) { return item.title && item.title.trim() ? item.title : item.id; }

    // The choices of the QA scenario list; scenarios that share a title carry their id.
    function fillQAOptions(select, scenarios) {
        select.textContent = '';
        const placeholder = P.element('option', '', scenarios.length ? 'Select QA scenario\u2026' : 'No QA scenario linked');
        placeholder.value = '';
        select.append(placeholder);
        const titleCounts = new Map();
        scenarios.forEach(function(item) {
            const base = scenarioName(item);
            titleCounts.set(base, (titleCounts.get(base) || 0) + 1);
        });
        scenarios.forEach(function(item) {
            const base = scenarioName(item);
            const label = titleCounts.get(base) > 1 ? base + ' (' + item.id + ')' : base;
            const option = P.element('option', '', label);
            option.value = item.id;
            select.append(option);
        });
    }

    function showQAStatus(status, link, existing) {
        const state = !link ? 'noLink' : existing ? 'linked' : 'deleted';
        status.setAttribute('data-qa-state', state);
        status.classList.toggle('process-warning', state === 'deleted');
        status.textContent = state === 'linked' ? 'Linked: ' + scenarioName(existing)
            : state === 'deleted' ? 'Linked QA scenario deleted: ' + (link.scenarioTitle || link.scenarioID)
            : 'No QA scenario linked';
    }

    // The state reported since the payload was built wins over the payload's own list.
    function qaList(context, name) {
        const state = context.payload.processState || {};
        return state[name] != null ? state[name] : (context.payload[name] || []);
    }

    // What the payload knows about the QA link of one step.
    function qaLinkOf(context) {
        const scenario = context.scenario, state = context.payload.processState || {};
        const workflowID = (scenario.originalID && scenario.originalID.length) ? scenario.originalID : scenario.id;
        const stepID = context.node.id;
        const qaLinks = qaList(context, 'qaLinks');
        const scenarios = qaList(context, 'qaScenarios');
        const link = qaLinks.find(function(item) { return item.workflowID === workflowID && item.stepID === stepID; }) || null;
        const existing = link ? (scenarios.find(function(item) { return item.id === link.scenarioID; }) || null) : null;
        return { workflowID: workflowID, stepID: stepID, scenarios: scenarios, link: link, existing: existing, error: state.qaLinkError };
    }

    function chooseQAScenario(current, actions, scenarioID) {
        if (!current.workflowID || !current.stepID) return;
        if (scenarioID) {
            if (actions.setQALink) actions.setQALink(current.workflowID, current.stepID, scenarioID);
        } else if (current.hasLink) {
            if (actions.removeQALink) actions.removeQALink(current.workflowID, current.stepID);
        }
    }

    // `current` is the step the section shows and its link; the handlers act on it.
    function bindQAActions(current, actions) {
        const select = P.element('select', 'process-qa-select');
        select.setAttribute('aria-label', 'Linked QA scenario');
        const open = P.button('Open QA scenario', function() {
            if (current.existingScenarioID && actions.openQAScenario) actions.openQAScenario(current.existingScenarioID);
        }, 'arch-btn process-qa-open');
        open.hidden = true;
        const remove = P.button('Remove link', function() {
            if (current.workflowID && current.stepID && current.hasLink && actions.removeQALink) {
                actions.removeQALink(current.workflowID, current.stepID);
            }
        }, 'arch-btn process-qa-remove');
        remove.hidden = true;
        select.addEventListener('change', function() { chooseQAScenario(current, actions, select.value); });
        return { select: select, open: open, remove: remove };
    }

    function makeQASection(actions) {
        const element = P.element('div', 'process-qa-section');
        element.setAttribute('data-process-qa', 'true');
        const heading = P.element('h5', '', 'QA scenario');
        const status = P.element('div', 'process-qa-status');
        status.setAttribute('data-qa-state', 'noLink');
        const controls = P.element('div', 'process-qa-controls');
        const current = { workflowID: null, stepID: null, hasLink: false, existingScenarioID: null };
        const buttons = bindQAActions(current, actions);
        controls.append(buttons.select, buttons.open, buttons.remove);
        const emptyHint = P.element('div', 'process-qa-hint arch-muted', 'No QA scenarios in this project yet.');
        emptyHint.hidden = true;
        const errorLine = P.element('div', 'process-qa-error process-warning');
        errorLine.hidden = true;
        element.append(heading, status, controls, emptyHint, errorLine);
        let scenariosStamp = null;

        function clear() {
            Object.assign(current, { workflowID: null, stepID: null, hasLink: false, existingScenarioID: null });
        }

        function render(context) {
            const qa = qaLinkOf(context), existing = qa.existing;
            Object.assign(current, { workflowID: qa.workflowID, stepID: qa.stepID, hasLink: !!qa.link,
                existingScenarioID: existing ? existing.id : null });
            showQAStatus(status, qa.link, existing);
            const nextStamp = JSON.stringify(qa.scenarios.map(function(item) { return [item.id, item.title || '']; }));
            if (scenariosStamp !== nextStamp) {
                scenariosStamp = nextStamp;
                fillQAOptions(buttons.select, qa.scenarios);
            }
            buttons.select.value = existing ? existing.id : '';
            buttons.select.disabled = qa.scenarios.length === 0;
            buttons.open.hidden = !existing;
            buttons.remove.hidden = !qa.link;
            emptyHint.hidden = qa.scenarios.length > 0;
            errorLine.textContent = qa.error || '';
            errorLine.hidden = !qa.error;
        }

        return { element: element, render: render, clear: clear };
    }

    function makeExplainPanel(actions) {
        const element = P.element('section', 'process-explain-panel');
        const explainHead = P.element('div', 'process-panel-head');
        explainHead.append(P.element('h4', '', 'Explain'), P.element('span', 'arch-muted', 'For the selected block and excerpt'));
        const explanation = P.element('div', 'process-explanation'); explanation.setAttribute('aria-live', 'polite');
        const qa = makeQASection(actions);
        element.append(explainHead, explanation, qa.element);

        function explain(node, source) {
            explanation.textContent = '';
            const fields = [['Purpose', node.explanation], ['This excerpt', source && source.note],
                ['Input', node.input], ['Output and continuation', node.output]];
            fields.forEach(function(pair) {
                if (!pair[1]) return;
                const part = P.element('div', 'process-explain-item');
                part.append(P.element('h5', '', pair[0]), P.element('p', '', pair[1])); explanation.append(part);
            });
        }

        return { element: element, explain: explain, qa: qa };
    }

    function connectionList(title, items, byID, actions) {
        const section = P.element('div', 'process-connection-list');
        section.append(P.element('h5', '', title + ' connections'));
        if (!items.length) section.append(P.element('span', 'arch-muted', 'No connection at this level'));
        items.forEach(function(item) {
            const target = byID.get(item.other);
            const link = P.button((target ? target.title : item.other) + ': ' + item.edge.label,
                function() { actions.navigate(item.other); }, 'process-reference');
            link.classList.toggle('is-return', item.edge.kind === 'return');
            if (item.boundary) link.title = 'Connection outside the current group';
            section.append(link);
        });
        return section;
    }

    function makePanel(parent, actions) {
        const host = P.element('section', 'process-inspector');
        host.setAttribute('aria-label', 'Selected block code and explanation');
        const heading = makeHeading(actions);
        const columns = P.element('div', 'process-columns');
        const code = makeCodePanel(actions);
        const explanation = makeExplainPanel(actions);
        columns.append(code.element, explanation.element);
        const related = P.element('div', 'process-related');
        host.append(heading.element, columns, related); parent.append(host);

        function renderRelated(context) {
            const scenario = context.scenario;
            related.textContent = '';
            const connections = P.relations(scenario.graph, context.level || { edges: [], boundary: [] }, context.node.id);
            const byID = P.index(scenario.graph);
            [['Incoming', connections.incoming], ['Outgoing', connections.outgoing]].forEach(function(pair) {
                related.append(connectionList(pair[0], pair[1], byID, actions));
            });
        }

        function render(context) {
            const node = context.node;
            host.hidden = !node;
            if (!node) {
                code.clear(); explanation.qa.clear();
                code.showCode(null, 'empty'); return;
            }
            heading.show(node);
            code.render(context);
            explanation.explain(node, (node.sources || [])[context.source]);
            explanation.qa.render(context);
            renderRelated(context);
        }

        return { render: render, element: host };
    }

    Object.assign(P, { makePanel: makePanel });
})(window['MVProcess']);
