// Code Organism view: scenario steps, recorded occurrences and crossings.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.updateScenarioControls = updateScenarioControls;
    V.stepHit = stepHit;
    V.chooseScenarioRow = chooseScenarioRow;
    V.syncScenarioFromMap = syncScenarioFromMap;
    V.recordedTime = recordedTime;
    V.chooseRecordedOccurrence = chooseRecordedOccurrence;
    V.matchingSpanPair = matchingSpanPair;
    V.renderScenarioStep = renderScenarioStep;

    function updateScenarioControls() {
        const picker = V.scenarioPane.querySelector('[data-occurrences]');
        if (picker instanceof HTMLSelectElement) {
            picker.value = V.scenarioStep;
            if (!picker.value) picker.remove();
        }
        const direction = V.scenarioPane.querySelector('.organism-step-direction');
        const row = V.scenario?.byId.get(V.scenarioStep);
        if (direction) {
            const parents = row?.parents.map(id => V.scenario.byId.get(id)?.label).filter(Boolean) || [];
            const origin = row?.from && row?.to ? row.from + ' → ' + row.to + ' · ' :
                parents.length ? parents.join(' + ') + ' → ' : '';
            direction.textContent = row ? 'Current · ' + origin + row.kind + ' · ' + row.label :
                'No selected step · choose a row in this snapshot.';
        }
        for (const button of V.scenarioPane.querySelectorAll('[data-scenario-row]')) {
            button.setAttribute('aria-current', String(button.getAttribute('data-scenario-row') === V.scenarioStep));
        }
        for (const [id, delta] of [['previous', -1], ['next', 1]]) {
            const button = V.scenarioPane.querySelector('[data-scenario-control="' + id + '"]');
            if (button instanceof HTMLButtonElement) button.disabled = !V.scenarioNeighbor(Number(delta));
        }
    }

    function stepHit(row) {
        if (row.span) return { kind: 'span', id: row.id, item: row.span, side: row.side };
        if (row.gap) return { kind: 'scenarioStep', id: row.id, item: row };
        const entry = row.entryId && V.participation().byId.get(row.entryId);
        if (entry) return { kind: 'systemSite', id: entry.id, item: entry, organId: entry.points[0]?.home?.id };
        const cut = V.cutawayId && V.findOrgan(V.cutawayId);
        if (cut && row.source) {
            const detail = M.atlasAnatomy(V.visibleModel, V.visibleIdx, cut);
            const cell = detail.cells.find(c => c.fn?.id === row.fnId || c.roles.some(r =>
                r.site.filePath === row.source.filePath && r.site.line === row.source.line));
            if (cell) return { kind: 'atlasCell', id: cell.id, item: cell, organId: cut.id };
        }
        const item = V.visibleIdx.functionsById.get(row.fnId) ||
            V.visibleModel.files.find(f => f.filePath === row.source?.filePath) || V.visibleIdx.modulesById.get(row.moduleId);
        const kind = item === V.visibleIdx.functionsById.get(row.fnId) ? 'function' :
            item === V.visibleIdx.modulesById.get(row.moduleId) ? 'module' : 'file';
        return item ? { kind, id: item.id, item } : { kind: 'scenarioStep', id: row.id, item: row };
    }

    function chooseScenarioRow(id, playing = false) {
        const row = V.scenario?.byId.get(id);
        if (!row) return;
        if (!playing) V.pauseScenario();
        V.pendingStep = null;
        V.scenarioStep = id;
        updateScenarioControls();
        if (row.span || row.gap) {
            V.pausePlayback();
            V.seekTo(row.offsetMs);
        }
        const hit = stepHit(row);
        if (hit.kind === 'systemSite') V.overlays.add(hit.item.layer);
        const moduleId = hit.item?.moduleId || hit.item?.points?.[0]?.moduleId ||
            (row.span && M.spanTargetInfo(row.span).moduleId);
        if (V.cutawayId && moduleId && V.organOfModule(moduleId, row.fnId)?.id !== V.cutawayId) V.dismissCutaway();
        V.selectAndInspect(hit, { focusCamera: true, fromScenario: true });
        const pinned = row.fnId && V.participation().homes.get(row.fnId);
        if (pinned && !V.cutawayId) {
            V.sceneApi?.focusModule(pinned.moduleIds[0]);
        } else if (row.span && !V.cutawayId && row.span.resolution?.fileId && V.visibleIdx.filesById.has(row.span.resolution.fileId)) {
            V.sceneApi?.focusFile(row.span.resolution.fileId);
        } else if (moduleId && !V.cutawayId && (hit.kind === 'systemSite' || hit.kind === 'span')) V.sceneApi?.focusModule(moduleId);
        V.inspectorBody.scrollTop = 0;
        for (const button of V.scenarioPane.querySelectorAll('[data-scenario-row][aria-current="true"]')) {
            button.scrollIntoView({ block: 'nearest', inline: 'nearest' });
        }
    }

    function syncScenarioFromMap(hit) {
        if (!V.scenario || !hit) return;
        if (hit.kind === 'span' && V.currentState()?.comparison && V.scenarioRecord &&
            V.scenarioRecord.recordingId !== V.currentState().comparison['recording' + hit.side]?.recordingId) {
            V.syncScenario(true);
        }
        const choices = M.mapOccurrences(V.scenario.rows, hit);
        V.scenarioPane.querySelector('[data-occurrences]')?.remove();
        if (!choices.length) return;
        const selected = choices.find(row => row.id === V.scenarioStep) || choices[0];
        V.pauseScenario();
        if (V.scenarioRecord) {
            V.pausePlayback();
            V.seekTo(selected.offsetMs);
        }
        for (const group of selected.groups) V.collapsedCalls.delete(group);
        V.scenarioStep = selected.id;
        V.renderScenario();
        if (choices.length > 1) {
            const picker = document.createElement('select');
            picker.className = 'organism-select';
            picker.dataset.occurrences = '';
            picker.setAttribute('aria-label', 'Occurrences at this site');
            for (const [i, row] of choices.entries()) {
                const label = [String(i + 1) + ' of ' + choices.length, row.kind, row.label,
                    V.scenario.lanes.get(row.lane), V.scenarioRecord && recordedTime(row.offsetMs)].filter(Boolean).join(' · ');
                picker.add(new Option(label, row.id, false, row.id === V.scenarioStep));
            }
            picker.addEventListener('change', () => {
                const row = V.scenario.byId.get(picker.value);
                if (row.groups.some(group => V.collapsedCalls.has(group))) {
                    for (const group of row.groups) V.collapsedCalls.delete(group);
                    V.renderScenario();
                }
                chooseScenarioRow(row.id);
            });
            V.scenarioPane.querySelector('.organism-scenario-header').append(picker);
        }
        V.scenarioPane.querySelector('[aria-current="true"]')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
    }

    function recordedTime(ms) {
        return Number.isFinite(ms) ? Number(ms.toFixed(6)) + ' ms' : 'Unknown time';
    }

    function chooseRecordedOccurrence(id, side) {
        if (V.currentState()?.comparison && side && side !== V.selection?.side) {
            V.selection = { kind: 'span', id, side };
            V.syncScenario(true);
        }
        const row = V.scenario?.byId.get(id);
        if (!row) return;
        if (row.groups.some(group => V.collapsedCalls.delete(group))) V.renderScenario();
        chooseScenarioRow(id);
    }

    function appendRecordedMetadata(card, entries) {
        const meta = V.mkSection('Metadata', entries.length, false);
        meta.details.dataset.recordedMetadata = '';
        for (const item of entries) meta.body.append(V.factRow(item.label, item.value + (item.type ? ' · ' + item.type : '')));
        card.append(meta.details);
    }

    function recordedFacts(card, row, pairedCrossing) {
        if (row.gap) {
            card.append(V.factRow('Unobserved interval', recordedTime(row.offsetMs) + ' → ' + recordedTime(row.gap.endOffsetMs)));
            if (row.gap.parentSpanKey) card.append(V.factRow('Within span', row.gap.parentSpanKey));
            return;
        }
        const span = row.span;
        card.append(V.factRow('Elapsed', row.event ? recordedTime(row.offsetMs) :
            recordedTime(row.offsetMs) + ' → ' + recordedTime(span.endOffsetMs)),
            V.factRow('Span', span.spanKey), V.factRow('Span status', span.statusCode || 'Unknown'),
            V.factRow('Source precision', row.precision === 'none' ? 'Observed · no unique source' : row.precision));
        if (span.attemptNumber) card.append(V.factRow('Attempt', String(span.attemptNumber)));
        if (span.retryOfSpanKey) card.append(V.factRow('Retry of', span.retryOfSpanKey));
        if (span.parentSpanId) card.append(V.factRow('Parent', span.traceId + ':' + span.parentSpanId));
        if (!row.event || pairedCrossing) return;
        card.append(V.factRow('Operation', span.name), V.factRow('Message ID', row.event.messageId || 'Unavailable'));
        for (const link of row.delivery) {
            card.append(V.factRow('Delivery · ' + link.causalKind,
                recordedTime(link.sendOffsetMs) + ' → ' + recordedTime(link.receiveOffsetMs)));
        }
        if (!row.before.length && !row.after.length) card.append(V.factRow('Payload', 'Unavailable · metadata only'));
        appendRecordedMetadata(card, row.metadata);
    }

    function matchingSpanPair(cmp, spanKey, side) {
        return cmp?.pairs.find(pair => pair['spanKey' + side] === spanKey);
    }

    function pairedCrossing(row, cmp) {
        const pair = matchingSpanPair(cmp, row.span.spanKey, row.side);
        const crossing = pair?.crossings?.find(match => match['eventId' + row.side] === row.id);
        if (!crossing) return null;
        const card = V.mkEl('section', 'organism-recording-pair');
        card.dataset.pairedCrossing = '';
        card.append(V.mkEl('h5', '', 'Paired crossing'));
        for (const side of ['A', 'B']) {
            const recording = cmp['recording' + side];
            const span = recording.spans.find(item => item.spanKey === pair['spanKey' + side]);
            const eventId = crossing['eventId' + side];
            const event = span?.events.find((item, index) =>
                (item.occurrenceId || span.spanKey + ':event:' + index) === eventId);
            if (!event) continue;
            const { fields, metadata } = M.capturedMessage(span, event);
            const run = V.mkEl('div', 'organism-recording-side');
            run.dataset.comparisonSide = side;
            run.append(V.mkButton('Run ' + side + ' · ' + recording.name, () => chooseRecordedOccurrence(eventId, side), 'arch-btn'),
                V.factRow('Elapsed', recordedTime(event.offsetMs)), V.factRow('Span status', span.statusCode),
                V.factRow('Occurrence', eventId), V.factRow('Message ID', event.messageId || 'Unavailable'));
            const sent = event.kind === 'messageSend';
            const links = (recording.messageLinks || []).filter(link => (sent ? link.sendEventId : link.receiveEventId) === eventId);
            run.append(V.factRow('Crossing', links.length ? 'Observed delivery · ' + links.map(link => link.causalKind).join(', ') :
                sent ? 'Observed send · no confirmed receive' : 'Observed receipt · source send unresolved'));
            if (!fields.length) run.append(V.factRow('Payload', 'Unavailable · metadata only'));
            for (const { name, result } of crossing.fields) {
                const claims = fields.filter(field => field.expression === name);
                const field = V.mkSection(name, claims.length ? M.previewValue(claims[0]) : 'Unavailable', true);
                field.details.dataset.payloadField = name;
                field.details.dataset.capture = claims[0]?.status || 'unavailable';
                for (const claim of claims) {
                    field.body.append(V.factRow('Capture', claim.status), V.factRow('Type', claim.type));
                    for (const reason of claim.evidence) field.body.append(V.factRow('Binding', reason));
                }
                if (!claims.length) field.body.append(V.factRow('Capture', 'Unavailable'), V.factRow('Binding', 'No binding evidence'));
                field.body.append(V.factRow('Comparison', result === 'changed' ? 'Value changed' :
                    result === 'unchanged' ? 'Same recorded value' : 'Insufficient evidence'));
                field.details.dataset.payloadComparison = result;
                run.append(field.details);
            }
            appendRecordedMetadata(run, metadata);
            card.append(run);
        }
        return card;
    }

    function renderScenarioStep(row) {
        const card = V.mkEl('section', 'organism-scenario-detail');
        card.dataset.scenarioSelected = row.id;
        card.append(V.mkEl('h4', '', row.kind + ' · ' + row.label), V.factRow('Evidence', row.origin));
        const comparison = V.currentState()?.comparison;
        const paired = comparison && row.event ? pairedCrossing(row, comparison) : null;
        if (row.span || row.gap) recordedFacts(card, row, paired);
        if (!row.gap) card.append(V.factRow('Participants', (row.from || 'Unknown origin') + (row.to ? ' → ' + row.to : '')),
            V.factRow('Mechanism', row.mechanism || row.kind));
        if (row.outcome) card.append(V.factRow('Outcome', row.outcome));
        if (row.state) card.append(V.factRow('State', row.state));
        if (row.frame) {
            const memory = V.mkEl('div', 'organism-simulation-memory');
            memory.dataset.simulationMemory = '';
            memory.append(V.factRow('Memory after step', M.previewValue({ representation: JSON.stringify(row.frame) })));
            const next = V.scenario.rows[V.scenario.rows.indexOf(row) + 1];
            if (next?.state && next.before?.length) memory.append(V.factRow('Before next write',
                next.before[0].expression + ' · ' + M.previewValue(next.before[0])));
            card.append(memory);
        }
        if (row.source) card.append(V.factButton(M.fact('Open source', row.source, row.precision || 'line',
            row.observed ? 'Observation' : 'Source code'), V.scenario.snapshot));
        else if (!row.span && !row.gap) card.append(V.factRow('Source precision', row.precision || 'No unique source address'));
        if (paired) card.append(paired);
        else if (comparison && row.event) card.append(V.factRow('Crossing comparison', 'No unique event with the same direction and destination in the paired step'));
        const stages = paired || row.gap || row.span && !row.event ? [] : [['Before', row.before], ['After', row.after]];
        for (const [label, values] of stages) {
            const detail = V.mkSection(label, values?.length || 'Unavailable', true);
            for (const item of values || []) {
                const field = V.mkSection(item.expression || item.type || 'Value', M.previewValue(item), !!row.event);
                if (row.event) {
                    field.details.dataset.payloadField = item.expression;
                    field.details.dataset.capture = item.status;
                    field.body.append(V.factRow('Capture', item.status));
                    for (const reason of item.evidence) field.body.append(V.factRow('Binding', reason));
                }
                if (item.type) field.body.append(V.factRow('Type', item.type));
                if (item.destination) field.body.append(V.factRow('Destination', item.destination));
                field.body.append(V.factRow('Origin', item.origin));
                if (item.note) field.body.append(V.factRow('Fields', item.note));
                detail.body.append(field.details);
            }
            card.append(detail.details);
        }
        for (const [label, ids] of [['Causes', row.parents], ['Consequences', V.scenario.children.get(row.id) || []]]) {
            const list = V.mkSection(label, ids.length || 'None linked', false);
            list.details.dataset.scenarioDirection = label.toLowerCase();
            for (const id of ids) {
                const target = V.scenario.byId.get(id);
                if (target) list.body.append(V.mkButton(target.kind + ' · ' + target.label, () => {
                    for (const group of target.groups) V.collapsedCalls.delete(group);
                    V.renderScenario();
                    chooseScenarioRow(id);
                }, 'arch-btn'));
            }
            card.append(list.details);
        }
        if (V.scenario.rows.some(step => step.groups.includes(row.id))) {
            const collapsed = V.collapsedCalls.has(row.id);
            const button = V.mkButton(collapsed ? 'Expand call' : 'Collapse call', () => {
                if (collapsed) V.collapsedCalls.delete(row.id);
                else V.collapsedCalls.add(row.id);
                V.renderScenario();
                V.renderInspector();
                V.inspectorBody.querySelector('[data-collapse-call]')?.focus({ preventScroll: true });
            }, 'arch-btn');
            button.dataset.collapseCall = '';
            card.append(button);
        }
        V.inspectorBody.append(card);
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
