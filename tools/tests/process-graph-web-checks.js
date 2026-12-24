(function(global) {
    function answerLevel(fixture, payload, fields) {
        const key = fields.scenario + '|' + (fields.parent || '');
        payload.processState.levels[key] = fixture.levels[key];
        queueMicrotask(function() { global.setProcessState(payload.root, payload.processState); });
    }

    // Reports the loading state first and the excerpt one turn later, as the native side does.
    function answerSource(fixture, payload, fields) {
        const key = fields.scenario + '|' + fields.node + '|' + fields.index;
        function deliver() {
            payload.processState.snippets[key] = fixture.snippets[key];
            payload.processState.loading = null;
            global.setProcessState(payload.root, payload.processState);
        }
        payload.processState.loading = key;
        queueMicrotask(function() {
            global.setProcessState(payload.root, payload.processState);
            queueMicrotask(deliver);
        });
    }

    function setup(fixture) {
        const A = global.MVArchitecture;
        const payload = fixture.payload, requests = [];
        A.post = function(action, fields) {
            fields = fields || {}; requests.push({ action: action, fields: fields });
            if (action === 'processLevel') answerLevel(fixture, payload, fields);
            else if (action === 'processSource') answerSource(fixture, payload, fields);
        };
        global.showArchitecture(payload);
        document.querySelector('[data-arch-view="process"]').click();
        return { fixture: fixture, payload: payload, requests: requests };
    }

    // The process view as the checks read and drive it; `passed` counts the checks that held.
    function processPage(state) {
        let count = 0;
        const root = document.getElementById('arch-process');
        const q = function(selector) { return root.querySelector(selector); };
        function check(value, message) { if (!value) throw new Error(message); count++; }
        async function until(test, message) {
            const end = Date.now() + 12000;
            while (!test() && Date.now() < end) await new Promise(function(resolve) { setTimeout(resolve, 20); });
            check(test(), message);
        }
        function node(id) { return q('[data-process-node="' + id + '"]'); }
        function sourceCode() { return q('.process-code-host').textContent; }
        function clickText(text) {
            const button = Array.from(root.querySelectorAll('button')).find(function(button) { return button.textContent === text; });
            check(!!button, 'Button exists: ' + text); button.click();
        }
        function passed() { return count; }
        return { state, root, q, check, until, node, sourceCode, clickText, passed };
    }

    // All top-level blocks, and a click that shows the code of one.
    async function checkOverview(page) {
        const { root, q, check, until, node, sourceCode } = page;
        await until(function() { return !!node('11'); }, 'The real process view draws the top-level graph');
        check(root.querySelectorAll('.process-node').length === 14, 'All fourteen groups are visible');
        const entryBox = node('1').getBoundingClientRect(), mapBox = q('.process-viewport').getBoundingClientRect();
        check(entryBox.left >= mapBox.left + 16 && entryBox.left <= mapBox.left + 36, 'A large map starts near its leading edge without wasting half the viewport');
        check(root.querySelectorAll('.process-edge.is-return').length === 2, 'Both feedback paths are drawn');
        const group = node('11'); group.click();
        await until(function() { return sourceCode().includes('stage_11'); }, 'A click loads the selected code');
        check(q('.process-selection h3').textContent === 'Code task', 'The inspector describes the selected block');
        check(root.querySelectorAll('.process-node').length === 14, 'A single click keeps the overview open');
        check(node('11') === group, 'Source updates preserve the same block element for double-click');
        const originalTransform = q('.process-scene').style.transform;
        group.click();
        check(q('.process-scene').style.transform === originalTransform, 'Selecting a block keeps graph positions and zoom');
        return group;
    }

    // Double-click goes down two levels, to the sources of a nested block.
    async function checkDrillDown(page, group) {
        const { root, q, check, until, node, sourceCode } = page;
        group.dispatchEvent(new MouseEvent('dblclick', { bubbles: true, detail: 2 }));
        await until(function() { return !!node('11.2'); }, 'Double-click enters the group');
        check(root.querySelectorAll('.process-node').length === 4, 'The group exposes its four internal blocks');
        check(q('.process-breadcrumbs').textContent.includes('Code task'), 'The breadcrumb keeps the parent context');
        node('11.2').click();
        node('11.2').dispatchEvent(new MouseEvent('dblclick', { bubbles: true, detail: 2 }));
        await until(function() { return !!node('11.2.1'); }, 'Double-click opens the third level');
        await until(function() { return sourceCode().includes('stage_11_2_1'); }, 'Nested code follows the selected block');
        check(q('.process-breadcrumbs').textContent.includes('Imports'), 'The nested group remains named');
    }

    // Several excerpts of one block.
    async function checkSourceTabs(page) {
        const { root, q, check, until, sourceCode } = page;
        const tabs = root.querySelectorAll('.process-source-tab');
        check(tabs.length === 2, 'Multiple source excerpts are available'); tabs[1].click();
        await until(function() { return sourceCode().includes('guard_stage_11_2_1'); }, 'Switching sources changes the code');
        check(q('.process-source-path').textContent === 'rules.py:10-12', 'The selected citation is shown');
        check(root.querySelectorAll('.process-source-tab')[1] === tabs[1], 'Loading a source keeps its tab element and keyboard focus');
        check(q('.process-explanation').textContent.includes('The rule that guards this operation.'), 'Explain changes with the excerpt');
        check(q('.process-code-host .cm-content').getAttribute('contenteditable') === 'false', 'The excerpt is read-only');
        check(Array.from(root.querySelectorAll('.cm-lineNumbers .cm-gutterElement')).some(function(line) { return line.textContent === '10'; }), 'Line numbers start at the real source line');
    }

    // The full-file action, and a return to X-Ray.
    async function checkOpenAndReturn(page) {
        const { state, q, check, node, clickText } = page;
        clickText('Open full file');
        const opened = state.requests.filter(function(item) { return item.action === 'openFile'; }).pop();
        check(opened && opened.fields.path === 'rules.py' && opened.fields.line === 10, 'The full-file action carries the selected source location');
        global.showArchitecture(state.payload);
        check(q('.process-source-path').textContent === 'rules.py:10-12', 'Returning to X-Ray preserves the selected excerpt');
        check(q('.process-breadcrumbs').textContent.includes('Imports'), 'Returning preserves the nested group');
        check(node('11.2.1').textContent.includes('Leaf'), 'Leaf blocks visibly identify that they have no internal steps');
    }

    // The code panel collapses and comes back.
    async function checkPanelCollapse(page) {
        const { state, root, q, check, until, node, sourceCode, clickText } = page;
        const sourceReads = () => state.requests.filter(item => item.action === 'processSource').length;
        clickText('Hide Code + Explain');
        check(q('.process-inspector').hidden, 'The code and explanation panel collapses');
        const collapsedMap = q('.process-map').getBoundingClientRect();
        check(Math.abs(q('.process-viewport').getBoundingClientRect().height - collapsedMap.height) < 3
            && root.getBoundingClientRect().bottom - collapsedMap.bottom < 120, 'The collapsed map uses the available vertical space');
        const reads = sourceReads();
        node('11.2.2').click();
        check(sourceReads() === reads, 'A hidden inspector does not request any source');
        clickText('Show Code + Explain');
        await until(() => sourceCode().includes('stage_11_2_2'), 'Restoring the panel opens the selected block');
    }

    // Discovery started inside a nested group.
    async function checkNestedDiscovery(page) {
        const { state, check, until, node, clickText } = page;
        clickText('Find flows in this group');
        const nested = state.requests.at(-1);
        check(nested.action === 'discoverProcesses' && nested.fields.withinScenario === 'process-fixture'
            && nested.fields.node === '11.2', 'Discovery inside a nested group carries the exact process context');
        clickText('Back to parent flow');
        await until(() => !!node('11.2.2'), 'Returning from discovery restores the same nested map');
    }

    // Zoom and flow direction.
    async function checkZoomAndDirection(page) {
        const { q, check, until, node, clickText } = page;
        clickText('1:1');
        check(q('.process-zoom').textContent === '100%', 'Actual size makes the graph readable');
        clickText('+');
        check(parseInt(q('.process-zoom').textContent, 10) > 100, 'The zoom-in control works');
        clickText('-');
        const direction = q('[aria-label="Flow direction"]'); direction.value = 'DOWN'; direction.dispatchEvent(new Event('change'));
        await until(function() { return !!node('11.2.4'); }, 'The graph can run from top to bottom');
        const top = node('11.2.1').getBoundingClientRect(), bottom = node('11.2.4').getBoundingClientRect();
        check(bottom.y > top.y, 'Top-to-bottom direction changes the layout');
    }

    // Breadcrumbs lead back up to the overview.
    async function checkBreadcrumbs(page) {
        const { root, q, check, until, node } = page;
        const parentCrumb = Array.from(root.querySelectorAll('.process-breadcrumbs button')).find(function(button) { return button.textContent === 'Code task'; });
        check(!!parentCrumb, 'The ancestor group has a breadcrumb'); parentCrumb.click();
        await until(function() { return !!node('11.2'); }, 'An ancestor breadcrumb opens that group');
        check(node('11.2').getAttribute('aria-pressed') === 'true', 'Returning to the parent retains its selected child');
        const first = q('.process-breadcrumbs button'); first.click();
        await until(function() { return !!node('13'); }, 'The root breadcrumb returns to the overview');
    }

    // The inspector of the join, and Focus.
    async function checkFocus(page) {
        const { root, q, check, node } = page;
        node('13').click();
        check(q('.process-related').textContent.includes('Temporary failure'), 'The inspector retains the retry condition');
        check(q('.process-related').textContent.includes('Plan must be recalculated'), 'The inspector retains the replan condition');
        const checkbox = q('.process-context input'); checkbox.checked = true; checkbox.dispatchEvent(new Event('change'));
        check(Array.from(root.querySelectorAll('.process-edge-group')).some(function(edge) { return edge.style.display === 'none'; }), 'Focus hides unrelated connections without moving blocks');
        check(root.querySelectorAll('.process-node').length === 14, 'Focus retains the surrounding structure');
        checkbox.checked = false; checkbox.dispatchEvent(new Event('change'));
    }

    // Translation of the map.
    async function checkTranslation(page) {
        const { state, q, check, clickText } = page;
        const lang = q('[aria-label="Process language"]');
        lang.value = 'English'; lang.dispatchEvent(new Event('change'));
        clickText('Translate map');
        check(state.requests.at(-1).action === 'translateProcess' && state.requests.at(-1).fields.language === 'English', 'Translation names the map and target language');
    }

    // No project-wide graph in the scope of a chosen component; flows are found and traced inside it.
    function checkScopedView(page, view) {
        const { state, q, check, clickText } = page;
        const A = global.MVArchitecture;
        const child = { id: 'sub-' + view, parent: 'root', kind: 'component', name: 'Billing' };
        state.payload.snapshot.views.push({ id: view, nodes: [{ id: 'root', kind: 'root', name: 'Project' }, child], edges: [] });
        document.querySelector('[data-arch-view="' + view + '"]').click();
        A.ui.selected = child.id;
        document.querySelector('[data-arch-view="process"]').click();
        check(!q('.process-node') && q('.process-discovery').textContent.includes('Billing'), 'No project-wide graph leaks into ' + view + ' scope');
        clickText('Find flows');
        const action = state.requests.at(-1);
        check(action.action === 'discoverProcesses' && action.fields.node === child.id && action.fields.view === view, 'Discovery uses the selected ' + view + ' node');
        state.payload.snapshot.processCatalogs = [{ scope: view + '|' + child.id, language: 'English', flows: [
            {title: 'Invoice entry', question: 'How is an invoice received?', source: { path: 'flow.py', line: 2 }}] }];
        global.showArchitecture(state.payload);
        clickText('Invoice entry');
        check(state.requests.at(-1).action === 'traceProcess' && state.requests.at(-1).fields.question === 'How is an invoice received?'
            && state.requests.at(-1).fields.node === child.id, 'Choosing a discovered flow traces inside its scope');
    }

    async function run(state) {
        const page = processPage(state);
        const group = await checkOverview(page);
        await checkDrillDown(page, group);
        await checkSourceTabs(page);
        await checkOpenAndReturn(page);
        await checkPanelCollapse(page);
        await checkNestedDiscovery(page);
        await checkZoomAndDirection(page);
        await checkBreadcrumbs(page);
        await checkFocus(page);
        await checkTranslation(page);
        for (const view of ['code', 'logical']) checkScopedView(page, view);
        return { passed: page.passed(), requests: state.requests.length, blocks: state.payload.snapshot.processGraphs[0].graph.nodes.length };
    }

    global.ProcessGraphWebChecks = { setup: setup, run: run };
})(window);
