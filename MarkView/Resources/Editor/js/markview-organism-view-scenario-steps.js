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
        updateOccurrencePicker();
        updateStepDirection();
        for (const button of V.scenarioPane.querySelectorAll('[data-scenario-row]')) {
            button.setAttribute('aria-current', String(button.getAttribute('data-scenario-row') === V.scenarioStep));
        }
        for (const [id, delta] of [['previous', -1], ['next', 1]]) {
            const button = V.scenarioPane.querySelector('[data-scenario-control="' + id + '"]');
            if (button instanceof HTMLButtonElement) button.disabled = !V.scenarioNeighbor(Number(delta));
        }
    }

    function updateOccurrencePicker() {
        const picker = V.scenarioPane.querySelector('[data-occurrences]');
        if (!(picker instanceof HTMLSelectElement)) return;
        picker.value = V.scenarioStep;
        if (!picker.value) picker.remove();
    }

    function updateStepDirection() {
        const direction = V.scenarioPane.querySelector('.organism-step-direction');
        const row = V.scenario?.byId.get(V.scenarioStep);
        if (direction) direction.textContent = stepDirectionText(row);
    }

    function stepDirectionText(row) {
        const parents = row?.parents.map(id => V.scenario.byId.get(id)?.label).filter(Boolean) || [];
        const origin = row?.from && row?.to ? row.from + ' → ' + row.to + ' · ' :
            parents.length ? parents.join(' + ') + ' → ' : '';
        return row ? 'Current · ' + origin + row.kind + ' · ' + row.label :
            'No selected step · choose a row in this snapshot.';
    }

    function stepHit(row) {
        if (row.span) return { kind: 'span', id: row.id, item: row.span, side: row.side };
        if (row.gap) return { kind: 'scenarioStep', id: row.id, item: row };
        return systemSiteHit(row) || atlasCellHit(row) || sourceItemHit(row);
    }

    function systemSiteHit(row) {
        const entry = row.entryId && V.participation().byId.get(row.entryId);
        return entry ? { kind: 'systemSite', id: entry.id, item: entry, organId: entry.points[0]?.home?.id } : null;
    }

    function atlasCellHit(row) {
        const cut = V.cutawayId && V.findOrgan(V.cutawayId);
        if (!cut || !row.source) return null;
        const detail = M.atlasAnatomy(V.visibleModel, V.visibleIdx, cut);
        const cell = detail.cells.find(c => c.fn?.id === row.fnId || c.roles.some(r =>
            r.site.filePath === row.source.filePath && r.site.line === row.source.line));
        return cell ? { kind: 'atlasCell', id: cell.id, item: cell, organId: cut.id } : null;
    }

    function sourceItemHit(row) {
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
        const moduleId = hitModuleId(hit, row);
        if (V.cutawayId && moduleId && V.organOfModule(moduleId, row.fnId)?.id !== V.cutawayId) V.dismissCutaway();
        V.selectAndInspect(hit, { focusCamera: true, fromScenario: true });
        focusStepOnMap(hit, row, moduleId);
        V.inspectorBody.scrollTop = 0;
        for (const button of V.scenarioPane.querySelectorAll('[data-scenario-row][aria-current="true"]')) {
            button.scrollIntoView({ block: 'nearest', inline: 'nearest' });
        }
    }

    function hitModuleId(hit, row) {
        return hit.item?.moduleId || hit.item?.points?.[0]?.moduleId ||
            (row.span && M.spanTargetInfo(row.span).moduleId);
    }

    function focusStepOnMap(hit, row, moduleId) {
        const pinned = row.fnId && V.participation().homes.get(row.fnId);
        if (V.cutawayId) return;
        if (pinned) {
            V.sceneApi?.focusModule(pinned.moduleIds[0]);
        } else if (row.span && row.span.resolution?.fileId && V.visibleIdx.filesById.has(row.span.resolution.fileId)) {
            V.sceneApi?.focusFile(row.span.resolution.fileId);
        } else if (moduleId && (hit.kind === 'systemSite' || hit.kind === 'span')) V.sceneApi?.focusModule(moduleId);
    }

    function syncScenarioFromMap(hit) {
        if (!V.scenario || !hit) return;
        if (isFromOtherRun(hit)) V.syncScenario(true);
        const choices = M.mapOccurrences(V.scenario.rows, hit);
        V.scenarioPane.querySelector('[data-occurrences]')?.remove();
        if (!choices.length) return;
        revealOccurrence(choices.find(row => row.id === V.scenarioStep) || choices[0]);
        if (choices.length > 1) appendOccurrencePicker(choices);
        V.scenarioPane.querySelector('[aria-current="true"]')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
    }

    function isFromOtherRun(hit) {
        return hit.kind === 'span' && V.currentState()?.comparison && V.scenarioRecord &&
            V.scenarioRecord.recordingId !== V.currentState().comparison['recording' + hit.side]?.recordingId;
    }

    function revealOccurrence(selected) {
        V.pauseScenario();
        if (V.scenarioRecord) {
            V.pausePlayback();
            V.seekTo(selected.offsetMs);
        }
        for (const group of selected.groups) V.collapsedCalls.delete(group);
        V.scenarioStep = selected.id;
        V.renderScenario();
    }

    function appendOccurrencePicker(choices) {
        const picker = document.createElement('select');
        picker.className = 'organism-select';
        picker.dataset.occurrences = '';
        picker.setAttribute('aria-label', 'Occurrences at this site');
        for (const [i, row] of choices.entries()) {
            const label = [String(i + 1) + ' of ' + choices.length, row.kind, row.label,
                V.scenario.lanes.get(row.lane), V.scenarioRecord && recordedTime(row.offsetMs)].filter(Boolean).join(' · ');
            picker.add(new Option(label, row.id, false, row.id === V.scenarioStep));
        }
        picker.addEventListener('change', () => chooseOccurrence(picker.value));
        V.scenarioPane.querySelector('.organism-scenario-header').append(picker);
    }

    function chooseOccurrence(id) {
        const row = V.scenario.byId.get(id);
        if (row.groups.some(group => V.collapsedCalls.has(group))) {
            for (const group of row.groups) V.collapsedCalls.delete(group);
            V.renderScenario();
        }
        chooseScenarioRow(row.id);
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
            gapFacts(card, row);
            return;
        }
        spanFacts(card, row);
        if (row.event && !pairedCrossing) messageFacts(card, row);
    }

    function gapFacts(card, row) {
        card.append(V.factRow('Unobserved interval', recordedTime(row.offsetMs) + ' → ' + recordedTime(row.gap.endOffsetMs)));
        if (row.gap.parentSpanKey) card.append(V.factRow('Within span', row.gap.parentSpanKey));
    }

    function spanFacts(card, row) {
        const span = row.span;
        card.append(V.factRow('Elapsed', row.event ? recordedTime(row.offsetMs) :
            recordedTime(row.offsetMs) + ' → ' + recordedTime(span.endOffsetMs)),
            V.factRow('Span', span.spanKey), V.factRow('Span status', span.statusCode || 'Unknown'),
            V.factRow('Source precision', row.precision === 'none' ? 'Observed · no unique source' : row.precision));
        if (span.attemptNumber) card.append(V.factRow('Attempt', String(span.attemptNumber)));
        if (span.retryOfSpanKey) card.append(V.factRow('Retry of', span.retryOfSpanKey));
        if (span.parentSpanId) card.append(V.factRow('Parent', span.traceId + ':' + span.parentSpanId));
    }

    function messageFacts(card, row) {
        card.append(V.factRow('Operation', row.span.name), V.factRow('Message ID', row.event.messageId || 'Unavailable'));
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
            const run = crossingRun(cmp, pair, crossing, side);
            if (run) card.append(run);
        }
        return card;
    }

    /** One recording's side of a paired crossing, or nothing when that run has no such event. */
    function crossingRun(cmp, pair, crossing, side) {
        const recording = cmp['recording' + side];
        const span = recording.spans.find(item => item.spanKey === pair['spanKey' + side]);
        const eventId = crossing['eventId' + side];
        const event = span?.events.find((item, index) =>
            (item.occurrenceId || span.spanKey + ':event:' + index) === eventId);
        if (!event) return null;
        const { fields, metadata } = M.capturedMessage(span, event);
        const run = V.mkEl('div', 'organism-recording-side');
        run.dataset.comparisonSide = side;
        run.append(V.mkButton('Run ' + side + ' · ' + recording.name, () => chooseRecordedOccurrence(eventId, side), 'arch-btn'),
            V.factRow('Elapsed', recordedTime(event.offsetMs)), V.factRow('Span status', span.statusCode),
            V.factRow('Occurrence', eventId), V.factRow('Message ID', event.messageId || 'Unavailable'));
        run.append(V.factRow('Crossing', crossingDeliveryText(recording, event, eventId)));
        if (!fields.length) run.append(V.factRow('Payload', 'Unavailable · metadata only'));
        for (const compared of crossing.fields) run.append(payloadFieldSection(compared, fields));
        appendRecordedMetadata(run, metadata);
        return run;
    }

    function crossingDeliveryText(recording, event, eventId) {
        const sent = event.kind === 'messageSend';
        const links = (recording.messageLinks || []).filter(link => (sent ? link.sendEventId : link.receiveEventId) === eventId);
        if (links.length) return 'Observed delivery · ' + links.map(link => link.causalKind).join(', ');
        return sent ? 'Observed send · no confirmed receive' : 'Observed receipt · source send unresolved';
    }

    function payloadFieldSection({ name, result }, fields) {
        const claims = fields.filter(field => field.expression === name);
        const field = V.mkSection(name, claims.length ? M.previewValue(claims[0]) : 'Unavailable', true);
        field.details.dataset.payloadField = name;
        field.details.dataset.capture = claims[0]?.status || 'unavailable';
        for (const claim of claims) {
            field.body.append(V.factRow('Capture', claim.status), V.factRow('Type', claim.type));
            for (const reason of claim.evidence) field.body.append(V.factRow('Binding', reason));
        }
        if (!claims.length) field.body.append(V.factRow('Capture', 'Unavailable'), V.factRow('Binding', 'No binding evidence'));
        field.body.append(V.factRow('Comparison', comparisonText(result)));
        field.details.dataset.payloadComparison = result;
        return field.details;
    }

    function comparisonText(result) {
        if (result === 'changed') return 'Value changed';
        return result === 'unchanged' ? 'Same recorded value' : 'Insufficient evidence';
    }

    function renderScenarioStep(row) {
        const card = V.mkEl('section', 'organism-scenario-detail');
        card.dataset.scenarioSelected = row.id;
        card.append(V.mkEl('h4', '', row.kind + ' · ' + row.label), V.factRow('Evidence', row.origin));
        const comparison = V.currentState()?.comparison;
        const paired = comparison && row.event ? pairedCrossing(row, comparison) : null;
        if (row.span || row.gap) recordedFacts(card, row, paired);
        appendStepOutcome(card, row);
        if (row.frame) card.append(simulationMemory(row));
        appendStepSource(card, row);
        if (paired) card.append(paired);
        else if (comparison && row.event) card.append(V.factRow('Crossing comparison', 'No unique event with the same direction and destination in the paired step'));
        appendStepValues(card, row, paired);
        appendStepLinks(card, row);
        if (V.scenario.rows.some(step => step.groups.includes(row.id))) card.append(collapseCallButton(row));
        V.inspectorBody.append(card);
    }

    function appendStepOutcome(card, row) {
        if (!row.gap) card.append(V.factRow('Participants', (row.from || 'Unknown origin') + (row.to ? ' → ' + row.to : '')),
            V.factRow('Mechanism', row.mechanism || row.kind));
        if (row.outcome) card.append(V.factRow('Outcome', row.outcome));
        if (row.state) card.append(V.factRow('State', row.state));
    }

    function simulationMemory(row) {
        const memory = V.mkEl('div', 'organism-simulation-memory');
        memory.dataset.simulationMemory = '';
        memory.append(V.factRow('Memory after step', M.previewValue({ representation: JSON.stringify(row.frame) })));
        const next = V.scenario.rows[V.scenario.rows.indexOf(row) + 1];
        if (next?.state && next.before?.length) memory.append(V.factRow('Before next write',
            next.before[0].expression + ' · ' + M.previewValue(next.before[0])));
        return memory;
    }

    function appendStepSource(card, row) {
        if (row.source) card.append(V.factButton(M.fact('Open source', row.source, row.precision || 'line',
            row.observed ? 'Observation' : 'Source code'), V.scenario.snapshot));
        else if (!row.span && !row.gap) card.append(V.factRow('Source precision', row.precision || 'No unique source address'));
    }

    /** Before and after values; a paired crossing, a gap and a whole span have none of their own. */
    function appendStepValues(card, row, paired) {
        if (paired || row.gap || row.span && !row.event) return;
        for (const [label, values] of [['Before', row.before], ['After', row.after]]) {
            const detail = V.mkSection(label, values?.length || 'Unavailable', true);
            for (const item of values || []) detail.body.append(stepValueSection(item, !!row.event));
            card.append(detail.details);
        }
    }

    function stepValueSection(item, isMessage) {
        const field = V.mkSection(item.expression || item.type || 'Value', M.previewValue(item), isMessage);
        if (isMessage) {
            field.details.dataset.payloadField = item.expression;
            field.details.dataset.capture = item.status;
            field.body.append(V.factRow('Capture', item.status));
            for (const reason of item.evidence) field.body.append(V.factRow('Binding', reason));
        }
        if (item.type) field.body.append(V.factRow('Type', item.type));
        if (item.destination) field.body.append(V.factRow('Destination', item.destination));
        field.body.append(V.factRow('Origin', item.origin));
        if (item.note) field.body.append(V.factRow('Fields', item.note));
        return field.details;
    }

    function appendStepLinks(card, row) {
        for (const [label, ids] of [['Causes', row.parents], ['Consequences', V.scenario.children.get(row.id) || []]]) {
            const list = V.mkSection(label, ids.length || 'None linked', false);
            list.details.dataset.scenarioDirection = label.toLowerCase();
            for (const id of ids) {
                const target = V.scenario.byId.get(id);
                if (target) list.body.append(linkedStepButton(target, id));
            }
            card.append(list.details);
        }
    }

    function linkedStepButton(target, id) {
        return V.mkButton(target.kind + ' · ' + target.label, () => {
            for (const group of target.groups) V.collapsedCalls.delete(group);
            V.renderScenario();
            chooseScenarioRow(id);
        }, 'arch-btn');
    }

    function collapseCallButton(row) {
        const collapsed = V.collapsedCalls.has(row.id);
        const button = V.mkButton(collapsed ? 'Expand call' : 'Collapse call', () => {
            if (collapsed) V.collapsedCalls.delete(row.id);
            else V.collapsedCalls.add(row.id);
            V.renderScenario();
            V.renderInspector();
            V.inspectorBody.querySelector('[data-collapse-call]')?.focus({ preventScroll: true });
        }, 'arch-btn');
        button.dataset.collapseCall = '';
        return button;
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
