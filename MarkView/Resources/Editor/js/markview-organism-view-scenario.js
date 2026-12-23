// Code Organism view: operation scenarios and their simulation edits.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.exploreButton = exploreButton;
    V.startAt = startAt;
    V.openScenario = openScenario;
    V.resetScenario = resetScenario;
    V.syncScenario = syncScenario;
    V.pauseScenario = pauseScenario;
    V.scenarioRows = scenarioRows;
    V.scenarioNeighbor = scenarioNeighbor;
    V.renderScenario = renderScenario;

    // Both source and recorded scenarios use occurrence IDs; elapsed tracks are
    // an additional view of a recording.
    function exploreButton(start) {
        const button = V.mkButton('Explore from source', () => openScenario(anchoredStart(start)), 'arch-btn');
        button.dataset.exploreSource = '';
        return button;
    }

    /** The start pinned to the function that holds its source line, when there is one. */
    function anchoredStart(start) {
        const loc = start.source;
        const fn = functionAtStart(start);
        const tokens = fn && V.visibleModel.anatomy?.sites?.scenario?.bodies?.[fn.id];
        const site = loc && tokens?.find(token => token.source.line === loc.line);
        return fn ? { ...start, fnId: fn.id, anchor: site && { expression: site.expression, kind: site.kind } } : start;
    }

    function functionAtStart(start) {
        if (start.fnId) return V.visibleIdx.functionsById.get(start.fnId);
        const loc = start.source;
        return loc && start.precision !== 'file' &&
            V.visibleModel.functions.find(f => f.filePath === loc.filePath && f.sourceLocation.line <= loc.line &&
                (f.sourceLocation.endLine || f.sourceLocation.line) >= loc.line);
    }

    function startAt(entry) {
        return { label: entry.label, entryId: entry.id, signature: M.entrySignature(entry),
            source: entry.points[0]?.source };
    }

    function openScenario(start, example = null) {
        const st = V.currentState();
        V.scenarioRequest = { start, example, snapshot: V.visibleModel?.snapshotId };
        if (st?.activeRecording || st?.comparison) A.post('organismSelectRecording', {});
        else {
            syncScenario(true);
            if (V.selection?.kind === 'messageRoute') V.renderInspector();
            else V.chooseScenarioRow(V.scenarioStep);
        }
    }

    function resetScenario() {
        pauseScenario();
        V.scenario = null;
        V.scenarioStep = V.pendingStep = null;
        V.stepSelected = false;
        V.scenarioModel = null;
        V.scenarioRecord = null;
        V.collapsedCalls.clear();
        V.scenarioPane.replaceChildren();
        V.scenarioPane.hidden = true;
    }

    function syncScenario(force = false) {
        if (isModelUnavailable()) return;
        const st = V.currentState();
        const rec = shownRecording(st);
        if (hasStalePlacement(st)) V.syncSceneData();
        if (!rec && !V.scenarioRequest) {
            dropRecordedScenario();
            return;
        }
        if (!force && V.scenarioModel === V.visibleModel && V.scenarioRecord === rec) return;
        pauseScenario();
        const previous = shownScenario();
        V.pendingStep = null;
        V.scenarioModel = V.visibleModel;
        V.scenarioRecord = rec;
        V.collapsedCalls.clear();
        if (rec) syncRecordedScenario(st, rec, previous, force);
        else syncSourceScenario(previous, force);
        renderScenario();
    }

    function isModelUnavailable() {
        return !V.visibleModel || !V.visibleIdx || V.currentState()?.loading || V.currentState()?.building;
    }

    function hasStalePlacement(st) {
        return st?.comparison?.placementB && st.model.boundaries?.token !== V.visibleModel.boundaries?.token;
    }

    /** What is on screen now, to carry the chosen step over to the next scenario. */
    function shownScenario() {
        return {
            step: V.scenario?.byId.get(V.scenarioStep) || V.pendingStep,
            model: V.scenarioModel,
            recordingId: V.scenarioRecord?.recordingId
        };
    }

    function shownRecording(st) {
        if (!st?.comparison) return st?.activeRecording;
        return V.comparisonSide() === 'B' ? st.comparison.recordingB : st.comparison.recordingA;
    }

    function selectsRecordedItem() {
        return ['span', 'error', 'scenarioStep'].includes(V.selection?.kind);
    }

    function dropRecordedScenario() {
        if (V.scenarioRecord && selectsRecordedItem()) {
            V.selection = null;
            V.sceneApi?.setSelection(null);
        }
        if (V.scenario) resetScenario();
    }

    function recordingSide(st, rec) {
        if (!st?.comparison) return 'single';
        return rec === st.comparison.recordingA ? 'A' : 'B';
    }

    function syncRecordedScenario(st, rec, previous, force) {
        V.scenario = M.recordedScenario(st.model, rec, recordingSide(st, rec));
        const picked = selectsRecordedItem();
        const sameRun = previous.recordingId === rec.recordingId;
        const wanted = picked ? V.selection.id : sameRun && previous.step?.id;
        const available = (force || !previous.recordingId || sameRun) && V.scenario.byId.has(wanted);
        V.scenarioStep = available ? wanted : V.scenario.initial;
        if (picked) restoreRecordedSelection(wanted, available);
    }

    function restoreRecordedSelection(wanted, available) {
        const row = available && V.scenario.byId.get(wanted);
        V.missingSelection = row ? null : { name: 'recorded step · ' + wanted };
        V.selection = row ? V.stepHit(row) : null;
        V.sceneApi?.setSelection(V.selection);
    }

    function syncSourceScenario(previous, force) {
        const { start, example, snapshot } = V.scenarioRequest;
        const isNewSnapshot = V.visibleModel.snapshotId !== snapshot || previous.model && previous.model !== V.visibleModel;
        const index = V.participation();
        const seed = sourceSeed(start, index, isNewSnapshot);
        const plan = M.simulationPlan(V.visibleModel, V.visibleIdx, index, seed);
        const fixture = V.visibleModel.snapshotId === snapshot && (V.scenarioRequest.fixture || example && plan?.defaults);
        const simulation = plan && fixture && plan.run(fixture);
        V.scenario = simulation && !simulation.errors.size ? simulation : M.sourceScenario(V.visibleModel, V.visibleIdx, index, seed);
        V.scenario.plan = plan;
        restoreSourceStep(previous, force);
    }

    /** The requested start, re-addressed in the shown snapshot. */
    function sourceSeed(start, index, isNewSnapshot) {
        const seed = { ...start };
        if (isLostEntry(start, index)) {
            seed.source = null;
            seed.precision = 'none';
        } else if (start.fnId && isNewSnapshot && !start.entryId) {
            seed.source = movedFunctionSource(start);
        } else if (isNewSnapshot && !start.entryId && !start.topic && !start.fnId) {
            readdressToFile(seed, start);
        }
        return seed;
    }

    function isLostEntry(start, index) {
        return start.entryId && !index.byId.has(start.entryId) && index.signatures.get(start.signature)?.length !== 1;
    }

    function readdressToFile(seed, start) {
        const file = V.visibleModel.files.find(f => f.filePath === start.source?.filePath);
        seed.source = file?.sourceLocation;
        seed.precision = file ? 'file' : seed.moduleId ? 'module' : 'none';
    }

    function movedFunctionSource(start) {
        const fn = V.visibleIdx.functionsById.get(start.fnId);
        const tokens = V.visibleModel.anatomy?.sites?.scenario?.bodies?.[start.fnId];
        const matches = start.anchor && tokens?.filter(token =>
            token.expression === start.anchor.expression && token.kind === start.anchor.kind);
        return matches?.length === 1 ? matches[0].source : fn?.sourceLocation;
    }

    // Display ordinals can be reused for unrelated steps. Across revisions
    // require the same source owner and a unique operation in that file.
    function restoreSourceStep(previous, force) {
        const before = previous.step;
        const candidates = !force && !previous.recordingId && before && sameOperationRows(before);
        const matched = matchingStep(candidates, before);
        V.scenarioStep = matched ? matched.id : V.scenario.initial;
        if (candidates && !matched) holdPendingStep(before);
    }

    function sameOperationRows(before) {
        return V.scenario.rows.filter(row =>
            row.kind === before.kind && row.label === before.label && row.fnId === before.fnId &&
            row.moduleId === before.moduleId && row.source?.filePath === before.source?.filePath);
    }

    function matchingStep(candidates, before) {
        const exact = candidates && candidates.find(row => row.id === before.id &&
            row.source?.line === before.source?.line && row.entryId === before.entryId);
        return exact || (candidates?.length === 1 && (before.fnId || before.source?.filePath || before.moduleId) && candidates[0]);
    }

    function holdPendingStep(before) {
        const { id, kind, label, source, moduleId, fnId, entryId } = before;
        V.pendingStep = { id, kind, label, moduleId, fnId, entryId,
            source: source && { filePath: source.filePath, line: source.line } };
        if (V.stepSelected) V.missingSelection = { name: 'scenario step · ' + label };
        V.scenarioStep = null;
    }

    function pauseScenario() {
        if (V.scenarioTimer) window.clearInterval(V.scenarioTimer);
        V.scenarioTimer = 0;
        if (V.scenarioPlay) V.scenarioPlay.textContent = 'Play';
    }

    function scenarioRows() {
        return V.scenario?.rows.filter(row => !row.groups.some(id => V.collapsedCalls.has(id))) || [];
    }

    function scenarioNeighbor(delta) {
        const rows = scenarioRows(), index = rows.findIndex(row => row.id === V.scenarioStep);
        return rows[index + delta];
    }

    function editSimulation(plan) {
        pauseScenario();
        const form = simulationForm(plan, V.scenario);
        const dialog = form.dialog;
        const footer = V.mkEl('div', 'organism-simulation-footer');
        footer.append(form.summary, simulationActions(form));
        dialog.append(simulationPanel(form), footer);
        dialog.addEventListener('close', () => dialog.remove(), { once: true });
        V.scenarioPane.append(dialog);
        refreshSimulation(form);
        dialog.showModal();
    }

    /** The dialog's state and inputs, filled from the shown simulation or the plan's defaults. */
    function simulationForm(plan, active) {
        const saved = V.scenario.fixture || plan.defaults;
        const choices = new Map(saved.choices);
        const dialog = document.createElement('dialog');
        dialog.className = 'organism-simulation';
        dialog.setAttribute('aria-label', 'Simulate ' + plan.fn.name);
        const outcomes = V.mkEl('div', 'organism-simulation-choices');
        const summary = V.mkEl('span', 'arch-muted');
        summary.setAttribute('role', 'status');
        const types = plan.inputs.map(arg => arg.name + ' · ' + arg.type).join(', ');
        const input = simulationField('Arguments' + (types ? ' · ' + types : ''), 'input', saved.input, 2);
        const memory = simulationField('Initial memory · named maps', 'memory', saved.memory, 1);
        const opaque = document.createElement('input');
        opaque.type = 'checkbox';
        opaque.checked = saved.opaque;
        opaque.dataset.simulationField = 'opaque';
        return { plan, active, choices, dialog, outcomes, summary, input, memory, opaque,
            run: /** @type {any} */ (null) };
    }

    function simulationField(title, name, text, rows) {
        const label = document.createElement('label');
        const area = document.createElement('textarea');
        area.dataset.simulationField = name;
        area.spellcheck = false;
        area.rows = rows;
        area.maxLength = 16384;
        area.value = text;
        label.append(V.mkEl('strong', '', title), area);
        return { label, area };
    }

    function simulationActions(form) {
        form.run = V.mkButton('Run simulation', () => runSimulation(form), 'arch-btn organism-primary-btn');
        form.run.dataset.simulationRun = '';
        for (const element of [form.input.area, form.memory.area, form.opaque]) {
            element.addEventListener('input', () => refreshSimulation(form));
        }
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('Cancel', () => form.dialog.close()), form.run);
        return actions;
    }

    function simulationPanel(form) {
        const plan = form.plan;
        const panel = V.mkEl('div', 'organism-simulation-panel');
        const toggle = document.createElement('label');
        toggle.className = 'organism-simulation-toggle';
        const untyped = plan.unresolved.map(arg => arg.name).join(', ');
        toggle.append(form.opaque, 'Opaque input' + (untyped ? ' for ' + untyped : '') + ' · do not propagate these fields');
        panel.append(V.mkEl('h3', '', 'Simulate · ' + plan.fn.name),
            V.mkEl('p', 'arch-muted', 'All entries are assumptions. JSON values stay in this view. No external operations run.'),
            form.input.label);
        if (plan.opaqueOnly || untyped) panel.append(toggle);
        if (plan.memory.length) panel.append(form.memory.label, V.mkEl('span', 'arch-muted', plan.memory.join(', ')));
        panel.append(V.mkEl('h4', '', 'Boundary and branch assumptions'), form.outcomes);
        return panel;
    }

    function runSimulation(form) {
        const preview = refreshSimulation(form);
        if (preview.errors.size || V.scenario !== form.active) return;
        form.dialog.close();
        V.scenarioRequest.fixture = preview.fixture;
        V.scenarioRequest.snapshot = V.visibleModel.snapshotId;
        V.scenarioRequest.example = null;
        V.scenario = preview;
        V.scenario.plan = form.plan;
        V.collapsedCalls.clear();
        V.scenarioStep = preview.initial;
        renderScenario();
        V.chooseScenarioRow(V.scenarioStep);
    }

    function refreshSimulation(form, editing = null) {
        const fixture = { input: form.input.area.value, memory: form.memory.area.value,
            opaque: form.opaque.checked, choices: form.choices };
        const preview = form.plan.run(fixture);
        form.input.area.setAttribute('aria-invalid', String(preview.errors.has('input')));
        form.memory.area.setAttribute('aria-invalid', String(preview.errors.has('memory')));
        // Keep the active text area and selection while updating dependent choices.
        const keep = editing ? preview.controls.findIndex(item => item.id === editing.id) + 1 : 0;
        while (form.outcomes.childElementCount > keep) form.outcomes.lastElementChild.remove();
        if (keep) editing.area.setAttribute('aria-invalid', String(preview.errors.has(editing.id)));
        for (const item of preview.controls.slice(keep)) form.outcomes.append(simulationChoice(form, preview, item));
        const last = preview.rows.at(-1);
        form.summary.textContent = preview.errors.values().next().value ||
            (preview.rows.length + ' steps · ' + (last?.outcome || last?.label));
        form.summary.classList.toggle('organism-simulation-warning', !!preview.errors.size);
        form.run.disabled = !!preview.errors.size;
        return preview;
    }

    function simulationChoice(form, preview, item) {
        const group = V.mkEl('div', 'organism-simulation-choice');
        const title = document.createElement('label');
        const select = document.createElement('select');
        select.dataset.simulationChoice = item.label;
        for (const mode of item.options) select.add(new Option(mode, mode, false, item.mode === mode));
        title.append(V.mkEl('strong', '', item.label), select);
        group.append(title, V.mkEl('span', 'arch-muted', M.siteKey(item.source)));
        const response = simulationField(item.hint || 'Result · JSON', 'response', item.raw, 1);
        if (['Row', 'HTTP 200', 'HTTP 500', 'Success', 'Read value', 'Delivery order', 'Modeled result'].includes(item.mode)) {
            group.append(response.label);
            response.area.setAttribute('aria-invalid', String(preview.errors.has(item.id)));
        }
        const change = () => form.choices.set(item.id, { mode: select.value, raw: response.area.value });
        select.addEventListener('change', () => {
            change();
            refreshSimulation(form);
            const next = form.outcomes.querySelectorAll('select')[preview.controls.indexOf(item)];
            next?.focus({ preventScroll: true });
        });
        response.area.addEventListener('input', () => {
            change();
            refreshSimulation(form, { id: item.id, area: response.area });
        });
        return group;
    }

    function renderScenario() {
        V.scenarioPane.replaceChildren();
        V.scenarioPane.hidden = !V.scenario;
        if (!V.scenario) return;
        const header = scenarioHeader();
        const hint = V.mkEl('div', 'organism-scenario-hint',
            V.scenario.fixture ? 'Simulation only · supplied assumptions and derived values. No external effects.' :
                'Rows follow display order. Branches show possible or observed causal links.');
        const sheet = scenarioLanes();
        const direction = V.mkEl('div', 'organism-step-direction');
        direction.setAttribute('aria-live', 'polite');
        V.scenarioPane.append(header, hint, direction, sheet);
        V.updateScenarioControls();
    }

    function scenarioControl(name, id, action) {
        const button = V.mkButton(name, action, 'arch-btn');
        button.dataset.scenarioControl = id;
        return button;
    }

    function scenarioHeader() {
        const header = V.mkEl('div', 'organism-scenario-header');
        const title = V.mkEl('div', 'organism-scenario-title');
        title.append(V.mkEl('strong', '', V.scenario.mode + ' · ' + V.scenario.label),
            V.mkEl('span', 'arch-muted', V.scenario.revision));
        const prev = scenarioControl('Previous', 'previous', () => V.chooseScenarioRow(scenarioNeighbor(-1)?.id));
        const next = scenarioControl('Next', 'next', () => V.chooseScenarioRow(scenarioNeighbor(1)?.id));
        V.scenarioPlay = scenarioControl(V.scenarioTimer ? 'Pause' : 'Play', 'play', togglePlayback);
        header.append(title, prev, V.scenarioPlay, next);
        appendScenarioActions(header);
        return header;
    }

    function appendScenarioActions(header) {
        if (V.scenario.plan) header.append(scenarioControl(V.scenario.fixture ? 'Edit simulation' : 'Simulate', 'simulate',
            () => editSimulation(V.scenario.plan)));
        if (V.scenario.fixture) header.append(scenarioControl('Explore from source', 'explore', () => openScenario(V.scenarioRequest.start)));
        if (!V.scenarioRecord) header.append(scenarioControl('Close', 'close', () => {
            V.scenarioRequest = null;
            resetScenario();
            V.renderInspector();
        }));
    }

    function togglePlayback() {
        if (V.scenarioTimer) { pauseScenario(); return; }
        V.pausePlayback();
        if (!scenarioNeighbor(1)) V.chooseScenarioRow(scenarioRows()[0]?.id);
        V.scenarioTimer = window.setInterval(playNextStep, 700);
        V.scenarioPlay.textContent = 'Pause';
    }

    function playNextStep() {
        const step = scenarioNeighbor(1);
        if (!step) { pauseScenario(); return; }
        V.chooseScenarioRow(step.id, true);
    }

    function scenarioLanes() {
        const sheet = V.mkEl('div', 'organism-scenario-lanes');
        const columns = new Map();
        for (const row of scenarioRows()) {
            if (!columns.has(row.lane)) {
                const column = V.mkEl('div', 'organism-scenario-lane');
                column.dataset.scenarioLane = row.lane;
                column.append(V.mkEl('strong', '', V.scenario.lanes.get(row.lane)));
                columns.set(row.lane, column);
                sheet.append(column);
            }
            columns.get(row.lane).append(scenarioRowButton(row));
        }
        return sheet;
    }

    function scenarioRowButton(row) {
        const title = V.scenarioRecord ? [V.recordedTime(row.offsetMs), row.kind, row.label,
            row.span?.attemptNumber && 'Attempt ' + row.span.attemptNumber,
            row.boundary, row.event && row.outcome].filter(Boolean).join(' · ') : row.kind + ' · ' + row.label;
        const button = V.mkButton(title, () => V.chooseScenarioRow(row.id), 'arch-btn organism-scenario-row');
        button.dataset.scenarioRow = row.id;
        button.dataset.operation = row.kind;
        button.setAttribute('aria-current', String(row.id === V.scenarioStep));
        return button;
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
