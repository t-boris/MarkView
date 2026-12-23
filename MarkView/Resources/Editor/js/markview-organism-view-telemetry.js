// Code Organism view: the span and divergence pages and the mappings editor.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.renderSpanInspector = renderSpanInspector;
    V.renderDivergenceInspector = renderDivergenceInspector;
    V.renderUnpairedOccurrences = renderUnpairedOccurrences;
    V.renderMappingsEditor = renderMappingsEditor;

    /**
     * @param {any} rawItem
     * @param {string|null|undefined} side
     * @param {string|null} snapId
     */
    function renderSpanInspector(rawItem, side, snapId) {
        if (!rawItem) return;
        const st = V.currentState();
        let span = rawItem;
        if (!span.events && rawItem.spanKey) {
            const searchRecs = [];
            if (st && st.comparison) {
                if (side === 'B') searchRecs.push(st.comparison.recordingB, st.comparison.recordingA);
                else searchRecs.push(st.comparison.recordingA, st.comparison.recordingB);
            } else if (st && st.activeRecording) {
                searchRecs.push(st.activeRecording);
            }
            for (let i = 0; i < searchRecs.length; i++) {
                const found = ((searchRecs[i] && searchRecs[i].spans) || []).find(function (s) { return s.spanKey === rawItem.spanKey; });
                if (found) { span = found; break; }
            }
        }

        const target = M.spanTargetInfo(span);
        const recording = st.comparison ? (side === 'B' ? st.comparison.recordingB : st.comparison.recordingA) : st.activeRecording;
        if (V.visibleModel?.anatomy && span.attributes?.['markview.guard.rule']) {
            const index = V.participation();
            for (const [id, spans] of M.guardHits(index, recording, snapId)) {
                if (spans.some(hit => hit.spanKey === span.spanKey)) V.inspectorBody.append(V.siteRow(index.byId.get(id)));
            }
        }
        const boundary = M.recordedBoundaries(V.stateForSide(side).model, recording).get(span.spanKey);
        if (boundary) {
            V.callBoundary.hidden = false;
            V.callBoundary.textContent = boundary;
            V.inspectorBody.append(V.factRow('Boundary', boundary));
        }
        const sideLabel = side === 'A' ? 'Run A · ' : (side === 'B' ? 'Run B · ' : '');
        V.inspectorBody.append(V.mkEl('span', 'organism-kind-pill' + (span.statusCode === 'error' ? ' is-error' : ''),
            sideLabel + (span.statusCode === 'error' ? 'Recorded Error Span' : span.isWaitingInterval ? 'Waiting Interval' : 'Recorded Span')));
        V.inspectorBody.append(V.mkEl('h4', '', span.name || span.spanKey || 'Span'));
        V.inspectorBody.append(V.factRow('Occurrence', span.spanKey));
        if (span.parentSpanId) V.inspectorBody.append(V.factRow('↳ Parent', span.traceId + ':' + span.parentSpanId));
        V.whyHere(M.observation(span, V.visibleIdx));
        if (span.serviceName) V.inspectorBody.append(V.factRow('Service', span.serviceName));
        if (span.stepKey) V.inspectorBody.append(V.factRow('Step key', span.stepKey));
        if (span.attemptNumber) V.inspectorBody.append(V.factRow('Attempt #', String(span.attemptNumber)));
        V.inspectorBody.append(V.factRow('Timing', M.formatMs(span.startOffsetMs) + ' → ' + M.formatMs(span.endOffsetMs) + ' (' + M.formatMs(span.durationMs) + ')'));
        V.inspectorBody.append(V.factRow('Span status', span.statusCode || 'Unknown'));
        if (span.isWaitingInterval) V.inspectorBody.append(V.factRow('Wait kind', span.waitKind || 'recorded wait'));
        if (span.isRetryAttempt) V.inspectorBody.append(V.factRow('Retry of', span.retryOfSpanKey || 'explicitly linked'));
        if (span.statusCode === 'error') V.inspectorBody.append(V.factRow('Error', span.statusMessage || 'error'));
        V.inspectorBody.append(V.factRow('Mapping status', target.mapped ? ('Mapped (' + target.precision + ' via ' + target.source + ')') : 'Observed (unmapped — no unique target)'));
        const pair = V.matchingSpanPair(st.comparison, span.spanKey, side);
        if (pair) {
            const other = side === 'B' ? 'A' : 'B';
            V.inspectorBody.append(V.mkButton('Inspect paired step in Run ' + other,
                () => V.chooseRecordedOccurrence(pair['spanKey' + other], other), 'arch-btn'),
            V.factRow('Elapsed difference (B − A)', 'start ' + V.recordedTime(pair.startDeltaMs) +
                ' · duration ' + V.recordedTime(pair.durationDeltaMs)));
        }

        if (target.mapped) V.inspectorBody.append(V.exploreButton({ label: target.label, fnId: target.functionId,
            source: target.filePath ? { filePath: target.filePath, line: target.line || 1 } : null,
            moduleId: target.moduleId, precision: target.precision }));
        if (target.filePath) {
            V.inspectorBody.append(V.mkEl('div', 'arch-path', target.filePath + (target.line ? ':' + target.line : '')));
            V.inspectorBody.append(V.mkButton('Open Snapshot Source', function () {
                V.openSource(target.filePath, target.line || 1, undefined, snapId);
            }, 'arch-btn organism-primary-btn'));
        } else if (target.moduleId && V.visibleIdx && V.visibleIdx.modulesById.has(target.moduleId)) {
            const mod = V.visibleIdx.modulesById.get(target.moduleId);
            V.inspectorBody.append(V.mkButton('Inspect Module: ' + mod.name, function () {
                V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
            }, 'arch-btn'));
        }

        const evs = span.events || [];
        if (evs.length) {
            V.inspectorBody.append(V.mkEl('h5', '', 'Recorded Events (' + evs.length + ')'));
            evs.forEach(function (ev, i) {
                const line = ev.kind === 'messageSend' || ev.kind === 'messageReceive' ?
                    V.mkButton('', () => V.chooseRecordedOccurrence(ev.occurrenceId || span.spanKey + ':event:' + i, side),
                        'arch-btn organism-event-row') : V.mkEl('div', 'organism-event-row');
                const icon = ev.kind === 'messageSend' ? '↗ Send' : ev.kind === 'messageReceive' ? '↘ Receive' : ev.kind;
                line.textContent = icon + ' · ' + (ev.name || '') + (ev.destination ? ' [' + ev.destination + ']' : '') + ' @ ' + M.formatMs(ev.offsetMs);
                V.inspectorBody.append(line);
            });
        }
    }

    /**
     * @param {any} div
     * @param {string|null} snapId
     */
    function renderDivergenceInspector(div, snapId) {
        if (!div) return;
        const st = V.currentState();
        const cmpSnap = (st && st.comparison && st.comparison.snapshotId) || snapId;
        V.inspectorBody.append(V.mkEl('span', 'organism-kind-pill is-divergence', '✦ Divergence Point · ' + (div.kind || 'diff')));
        V.inspectorBody.append(V.mkEl('h4', '', div.summary || div.stepKey || 'Divergence'));
        V.inspectorBody.append(V.factRow('Elapsed offset', M.formatMs(div.offsetMs)));
        if (div.run) V.inspectorBody.append(V.factRow('Run', div.run === 'both' ? 'A and B' : div.run));
        if (div.stepKey) V.inspectorBody.append(V.factRow('Step key', div.stepKey));
        if (div.attemptNumber) V.inspectorBody.append(V.factRow('Attempt #', String(div.attemptNumber)));

        const res = div.resolution;
        if (res && res.filePath) {
            V.inspectorBody.append(V.mkEl('div', 'arch-path', res.filePath + (res.line ? ':' + res.line : '')));
            V.inspectorBody.append(V.mkButton('Open Snapshot Source at Line ' + (res.line || 1), function () {
                V.openSource(res.filePath, res.line || 1, undefined, cmpSnap);
            }, 'arch-btn organism-primary-btn'));
        }

        for (const { side, id, event } of M.divergenceOccurrences(div)) {
            V.inspectorBody.append(V.mkButton('Inspect Run ' + side + (event ? ' Crossing' : ' Span'),
                () => V.chooseRecordedOccurrence(id, side), 'arch-link'));
        }
    }

    function renderUnpairedOccurrences(cmp) {
        V.inspectorBody.append(V.mkEl('h4', '', 'Unpaired occurrences'));
        const reasons = { missingFields: 'Missing step key or attempt', ambiguousKey: 'Ambiguous step key and attempt',
            noCounterpart: 'No counterpart with this key and attempt' };
        for (const side of ['A', 'B']) {
            const items = cmp['onlyIn' + side] || [];
            const events = M.unpairedMessageEvents(cmp, side);
            const section = V.mkSection('Run ' + side + ' · ' + cmp['recording' + side].name, items.length + events.length, true);
            for (const item of items) {
                const label = item.name + (item.attemptNumber ? ' · attempt ' + item.attemptNumber : '');
                const button = V.mkButton(label, () => V.chooseRecordedOccurrence(item.spanKey, side), 'arch-btn');
                button.dataset.unpairedSpan = item.spanKey;
                section.body.append(button, V.factRow(reasons[item.reason], V.recordedTime(item.startOffsetMs) +
                    ' · ' + V.recordedTime(item.durationMs) + ' duration · ' + item.statusCode));
            }
            for (const event of events) {
                const button = V.mkButton(event.label, () => V.chooseRecordedOccurrence(event.id, side), 'arch-btn');
                button.dataset.unpairedEvent = event.id;
                section.body.append(button, V.factRow(event.reason, V.recordedTime(event.offsetMs)));
            }
            V.inspectorBody.append(section.details);
        }
    }

    /**
     * Project Trace-to-Source Mapping Table Editor (REQ-004, REQ-005).
     */
    function renderMappingsEditor() {
        const st = V.currentState();
        const mappings = (st && st.mappings) || { schemaVersion: 1, serviceOperations: [], serviceModules: [] };

        V.inspectorBody.append(V.mkEl('p', 'arch-muted organism-mapping-note',
            'Resolution order on import: (1) service + operation rule, (2) OTLP code attributes, (3) service-only rule to one module. Imported recordings keep their import-time mappings unchanged.'));

        const payloadRules = mappings.payloadMappings || [];
        V.inspectorBody.append(V.mkEl('h5', '', 'Message fields (' + payloadRules.length + ')'),
            V.mkEl('p', 'arch-muted organism-mapping-note', 'Edit payloadMappings in .dde/organism/trace-mappings.json and reopen the recording. Source mappings stay fixed.'));
        for (const rule of payloadRules) V.inspectorBody.append(V.factRow(rule.field,
            [rule.snapshotId, rule.service, rule.operation, rule.direction, rule.destination,
                (rule.scope || 'event') + '.' + rule.attribute].filter(Boolean).join(' · ')));

        V.inspectorBody.append(V.mkEl('h5', '', 'Service + Operation Rules (' + (mappings.serviceOperations || []).length + ')'));
        (mappings.serviceOperations || []).forEach(function (rule) {
            const card = V.mkEl('div', 'organism-mapping-card');
            const summary = (rule.service || '*') + ' :: ' + (rule.operation || '*') + ' → ' +
                (rule.targetKind || 'module') + ' ' + (rule.filePath || rule.modulePath || '') +
                (rule.functionName ? ' #' + (rule.enclosingType ? rule.enclosingType + '.' : '') + rule.functionName : '');
            card.append(V.mkEl('div', 'organism-mapping-text', summary));
            card.append(V.mkButton('Remove', function () {
                A.post('organismDeleteMapping', { kind: 'serviceOperation', id: rule.id });
            }, 'arch-btn organism-btn-xs'));
            V.inspectorBody.append(card);
        });

        const opForm = document.createElement('form');
        opForm.className = 'organism-mapping-form';
        const opSvc = V.mkInput('Service name', 'e.g. payments');
        const opName = V.mkInput('Operation / span name', 'e.g. POST /charge');
        const opKind = /** @type {HTMLSelectElement} */ (V.mkEl('select', 'organism-select'));
        opKind.setAttribute('aria-label', 'Target kind');
        [['module', 'Module'], ['file', 'File'], ['function', 'Function']].forEach(function (pair) {
            const o = /** @type {HTMLOptionElement} */ (document.createElement('option'));
            o.value = pair[0]; o.textContent = pair[1]; opKind.append(o);
        });
        const opMod = V.mkInput('Module path', 'e.g. services/payments');
        const opFile = V.mkInput('File path (for file/function)', 'e.g. services/payments/charge.go');
        const opType = V.mkInput('Enclosing type (optional)', 'e.g. ChargeHandler');
        const opFn = V.mkInput('Function name (for function)', 'e.g. Execute');
        const opSubmit = /** @type {HTMLButtonElement} */ (V.mkEl('button', 'arch-btn organism-primary-btn', 'Save Operation Rule'));
        opSubmit.type = 'submit';
        opForm.append(opSvc.wrap, opName.wrap, opKind, opMod.wrap, opFile.wrap, opType.wrap, opFn.wrap, opSubmit);
        opForm.addEventListener('submit', function (ev) {
            ev.preventDefault();
            if (!opSvc.input.value.trim() || !opName.input.value.trim()) return;
            /** @type {Record<string, any>} */
            const fields = {
                kind: 'serviceOperation',
                service: opSvc.input.value.trim(),
                operation: opName.input.value.trim(),
                targetKind: opKind.value
            };
            if (opMod.input.value.trim()) fields.modulePath = opMod.input.value.trim();
            if (opFile.input.value.trim()) fields.filePath = opFile.input.value.trim();
            if (opType.input.value.trim()) fields.enclosingType = opType.input.value.trim();
            if (opFn.input.value.trim()) fields.functionName = opFn.input.value.trim();
            A.post('organismSaveMapping', fields);
            opForm.reset();
        });
        V.inspectorBody.append(opForm);

        V.inspectorBody.append(V.mkEl('h5', '', 'Service-Only Module Rules (' + (mappings.serviceModules || []).length + ')'));
        (mappings.serviceModules || []).forEach(function (rule) {
            const card = V.mkEl('div', 'organism-mapping-card');
            card.append(V.mkEl('div', 'organism-mapping-text', (rule.service || '') + ' → module ' + (rule.modulePath || '')));
            card.append(V.mkButton('Remove', function () {
                A.post('organismDeleteMapping', { kind: 'serviceOnly', id: rule.id });
            }, 'arch-btn organism-btn-xs'));
            V.inspectorBody.append(card);
        });

        const svcForm = document.createElement('form');
        svcForm.className = 'organism-mapping-form';
        const sSvc = V.mkInput('Service name', 'e.g. ledger-worker');
        const sMod = V.mkInput('Target module path', 'e.g. services/ledger');
        const sSubmit = /** @type {HTMLButtonElement} */ (V.mkEl('button', 'arch-btn', 'Save Service Rule'));
        sSubmit.type = 'submit';
        svcForm.append(sSvc.wrap, sMod.wrap, sSubmit);
        svcForm.addEventListener('submit', function (ev) {
            ev.preventDefault();
            if (!sSvc.input.value.trim() || !sMod.input.value.trim()) return;
            A.post('organismSaveMapping', {
                kind: 'serviceOnly',
                service: sSvc.input.value.trim(),
                modulePath: sMod.input.value.trim()
            });
            svcForm.reset();
        });
        V.inspectorBody.append(svcForm);
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
