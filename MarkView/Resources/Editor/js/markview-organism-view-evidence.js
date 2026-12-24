// Code Organism view: controls, state resources, row evidence and external exchanges of a system.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.renderControl = renderControl;
    V.renderStateResource = renderStateResource;
    V.reachedChecks = reachedChecks;
    V.checkEvidence = checkEvidence;
    V.portChecks = portChecks;
    V.renderExchange = renderExchange;

    function renderControl(entry, snapId) {
        const index = V.participation();
        const section = V.mkSection('Control path', 'Source', true);
        const body = section.body;
        body.classList.add('organism-flow-block');
        appendHandler(body, entry, index, snapId);
        if (entry.fn) appendEntryFunction(body, entry, index, snapId);
        appendControlActions(body, entry, index, snapId);
        if (body.childElementCount) V.inspectorBody.append(section.details);
        if (entry.fn) V.renderOccurrences(V.currentState()?.activeRecording, entry.fn);
    }

    function invocationKind(mechanism) {
        if (mechanism === 'Dispatch') return 'Call';
        return mechanism === 'Enqueue' ? 'Possible worker' : 'Possible invocation';
    }

    /** The trigger of the entry and the local function that receives it. */
    function appendHandler(body, entry, index, snapId) {
        const handler = V.visibleIdx.functionsById.get(entry.handlerId);
        if (entry.trigger) body.append(V.factRow('Trigger', entry.trigger));
        if (!handler) return;
        const kind = invocationKind(entry.mechanism);
        const link = index.paths.get(handler.id);
        if (link) body.append(V.followOperation(link, kind + ' → ' + handler.name));
        else body.append(V.factButton(M.fact(kind + ' · ' + handler.name, handler.sourceLocation), snapId));
        if (entry.mechanism === 'Dispatch' && entry.returns?.length) {
            body.append(V.factRow('Returns to', entry.caller.name));
        }
    }

    /** The function of the entry: its callers, outputs, cell and triggers. */
    function appendEntryFunction(body, entry, index, snapId) {
        body.append(V.factButton(M.symbol(entry.fn), snapId));
        upstream(body, entry.fn);
        for (const item of entry.exchanges || []) if (item.boundary.direction === 'outbound') {
            body.append(V.followOperation(item, 'Output → ' + item.label));
        }
        appendCellLinks(body, entry.fn);
        for (const trigger of index.triggers.get(entry.fn.id) || []) body.append(V.siteRow(trigger));
    }

    function appendCellLinks(body, fn) {
        const group = V.organOfModule(fn.moduleId, fn.id);
        const cell = group && M.atlasAnatomy(V.visibleModel, V.visibleIdx, group).cells
            .find(c => c.functions.some(f => f.id === fn.id));
        if (cell) body.append(V.mkButton('Inside cell · ' + cell.name, () => V.inspectMember(group.id, 'atlasCell', cell)),
            V.mkButton('Organ · ' + group.name, () => V.selectOrgan(group.id)));
    }

    /** Where the block of an action goes: the body, or the column of its lane in the current group of lanes. */
    function laneLayout(body) {
        const lanes = new Map();
        let grid;
        return function (lane) {
            if (lane && !lanes.has(lane)) {
                if (!grid) {
                    grid = V.mkEl('div', 'organism-flow-lanes');
                    body.append(grid);
                }
                const column = V.mkEl('div', 'organism-flow-lane');
                column.dataset.controlLane = lane;
                column.append(V.mkEl('strong', '', 'Lane ' + lane));
                grid.append(column);
                lanes.set(lane, column);
            }
            if (!lane) grid = null;
            return lanes.get(lane) || body;
        };
    }

    function appendControlActions(body, entry, index, snapId) {
        const containerFor = laneLayout(body);
        for (const action of entry.actions || []) {
            const block = V.mkEl('div', 'organism-flow-block');
            block.dataset.controlAction = action.kind;
            containerFor(action.lane).append(block);
            appendActionSource(block, action, entry, snapId);
            if (action.entry) {
                const icon = action.entry.check ? '⬡ ' : '▣ ';
                block.append(V.followOperation(action.entry, icon + action.entry.label + ' · ' + action.kind));
            }
            appendActionTarget(block, action, entry, index, snapId);
        }
    }

    /** The condition, the site, the citations and the basis of an action. */
    function appendActionSource(block, action, entry, snapId) {
        const { source, kind, condition, basis } = action;
        if (condition) block.append(V.mkEl('span', 'arch-muted', condition));
        const label = kind + ' · ' + action.label;
        if (source) block.append(V.factButton(M.fact(label, source, 'line',
            entry.mechanism === 'ProcessGraph' ? 'ProcessGraph' : 'Source code'), snapId));
        else block.append(V.mkEl('strong', '', label + ' · external'));
        for (const cite of action.evidence || []) block.append(V.factButton(M.fact('ProcessGraph · ' + kind, cite), snapId));
        if (basis) block.append(V.mkEl('span', 'arch-muted', basis));
    }

    function appendActionTarget(block, action, entry, index, snapId) {
        const { kind } = action;
        const fn = V.visibleIdx.functionsById.get(action.target);
        if (fn) appendKnownTarget(block, { fn, kind }, { entry, index, snapId });
        else if (kind === 'Enqueue' || kind === 'Send') appendPeerRoutes(block, action.source, index);
        else if (kind === 'Task' || kind === 'Call') block.append(V.mkEl('span', 'arch-muted', 'Implementation unknown'));
    }

    function targetVerb(fn, kind, entry) {
        if (fn.id === entry.fn?.id) return '↻ Repeat';
        return kind === 'Call' ? '→ Enter' : '⇢ Execute';
    }

    function appendKnownTarget(block, { fn, kind }, { entry, index, snapId }) {
        const verb = targetVerb(fn, kind, entry);
        const path = index.paths.get(fn.id);
        if (path) block.append(V.followOperation(path, verb + ' · ' + fn.name));
        else block.append(V.factButton(M.fact(verb + ' · ' + fn.name, fn.sourceLocation, 'function'), snapId));
        if (kind !== 'Call') return;
        for (const loc of V.visibleModel.anatomy.sites.returns[fn.id] || []) {
            block.append(V.factButton(M.fact('↩ Return to ' + entry.fn.name, loc), snapId));
        }
    }

    function appendPeerRoutes(block, source, index) {
        const peers = index.bySite.get(M.siteKey(source)) || [];
        const routes = peers.filter(p => p.entry.layer === 'transport');
        for (const p of routes) block.append(V.siteRow(p.entry));
        if (!routes.length) block.append(V.mkEl('span', 'arch-muted', 'Execution target unknown'));
    }

    function renderStateResource(entry, snapId) {
        const { resource } = entry;
        const section = V.mkSection(resource.name, resource.kind === 'Memory' ? 'Process memory' : resource.kind, true);
        const body = section.body;
        body.classList.add('organism-flow-block');
        if (resource.client) body.append(V.factRow('SQL client', resource.client));
        const owner = resource.declaration;
        if (owner) body.append(V.factButton(M.fact('Owner · ' + owner.home?.name + ' · ' + resource.name, owner.source), snapId));
        else body.append(V.mkEl('p', 'arch-muted', entry.gap));
        const index = V.participation();
        for (const member of resource.entries) body.append(accessLine(resource, member, index, snapId));
        V.inspectorBody.append(section.details);
        if (resource.kind === 'Database') renderRowEvidence(resource, snapId);
    }

    function accessDirection(resource, access, { op, fn }) {
        const actor = op.home?.name + (fn ? ' · ' + fn.name : '');
        return access.role === 'Write' ? actor + ' → ' + resource.name : resource.name + ' → ' + actor;
    }

    function appendTransaction(line, resource, access, snapId) {
        for (const site of access.transaction || []) line.append(V.factButton(M.fact('Transaction · ' + site.role, site.source), snapId));
        if (resource.kind === 'Database' && !access.transaction) line.append(V.mkEl('span', 'arch-muted', 'Transaction unknown'));
    }

    /** One read or write of the resource: direction, triggers, site, transaction and control path. */
    function accessLine(resource, member, index, snapId) {
        const { access } = member;
        const op = member.points.find(p => p.role === access.role);
        const fn = V.visibleIdx.functionsById.get(access.functionId);
        const line = V.mkEl('div', 'organism-flow-block organism-flow-lane');
        line.dataset.access = access.role;
        line.append(V.mkEl('strong', '', accessDirection(resource, access, { op, fn })));
        for (const timer of index.triggers.get(access.functionId) || []) {
            line.append(V.followOperation(timer, timer.mechanism + ' trigger · ' + timer.label));
        }
        const button = V.factButton(M.fact(access.role + ' · ' + op.label, access.source), snapId);
        button.dataset.stateOperation = access.operation;
        line.append(button);
        appendTransaction(line, resource, access, snapId);
        const path = index.paths.get(access.handler || access.functionId);
        if (path) line.append(V.followOperation(path, 'Control → ' + path.label));
        return line;
    }

    function renderRowEvidence(resource, snapId) {
        const section = V.mkSection('Row versions', 'Evidence', true);
        const body = section.body;
        body.classList.add('organism-flow-block');
        body.append(V.mkEl('p', 'arch-muted',
            'Shared table only. A read needs the same row and a unique committed version. SQL alone cannot confirm a commit.'));
        V.inspectorBody.append(section.details);
        const recording = V.currentState()?.activeRecording;
        if (recording) appendRecordedRows(body, resource, recording, snapId);
        else appendModeledRows(body, resource, snapId);
    }

    function renderVersionLinks(destination, operations, snapId) {
        destination.replaceChildren();
        for (const result of M.versionLinks(operations)) {
            const { read, writer } = result;
            const row = V.mkEl('div', 'organism-flow-block organism-flow-lane');
            row.dataset.rowKey = read.key || 'unknown';
            if (writer) row.dataset.causalWriter = writer.id;
            row.append(V.mkEl('strong', '', (read.key || 'Unknown key') + ' · ' + result.candidates + ' writes'),
                V.mkEl('span', '', (writer ? 'Continuation · ' : 'No continuation · ') + result.reason));
            for (const op of [writer, read].filter(Boolean)) {
                row.append(V.factButton(M.fact(op.role + ' · ' + op.id, op.access.source, 'line', op.origin), snapId));
            }
            destination.append(row);
        }
    }

    function commitNote(op) {
        if (op.failed) return ' · unconfirmed';
        return op.committed ? ' · committed' : '';
    }

    /** The row versions a recorded run observed. */
    function appendRecordedRows(body, resource, recording, snapId) {
        const captured = M.observedAccesses(resource, recording, snapId);
        body.append(V.factRow('Recorded run', recording.name));
        for (const op of captured) body.append(V.factRow(op.id, op.role + ' · ' + (op.key || 'Key unknown') +
            ' · ' + (op.version || 'Version unknown') + commitNote(op)));
        if (!captured.length) body.append(V.mkEl('span', 'arch-muted', 'No operation with matching source and row evidence.'));
        const output = V.mkEl('div', 'organism-flow-block');
        renderVersionLinks(output, captured, snapId);
        body.append(output);
    }

    /** Without a recording the reader supplies the row versions on request. */
    function appendModeledRows(body, resource, snapId) {
        const form = V.mkEl('div', 'organism-flow-block');
        const output = V.mkEl('div', 'organism-flow-block');
        output.setAttribute('aria-live', 'polite');
        const fields = [];
        const simulate = V.mkButton('Model row versions', () => {
            simulate.remove();
            form.append(V.mkEl('span', 'arch-muted', 'Simulation inputs · assume one database and a later read. Supply each committed or read version. Blank means unknown.'));
            for (const [i, access] of resource.accesses.entries()) fields.push(appendVersionField(form, access, i));
            function update() {
                renderVersionLinks(output, fields.map(field => modeledOperation(resource, field)), snapId);
            }
            form.addEventListener('input', update);
            form.append(output);
            update();
        });
        body.append(simulate, form);
    }

    function appendVersionField(form, access, i) {
        const id = access.operation + ' #' + (i + 1);
        const label = document.createElement('label');
        label.textContent = id + ' · ' + (access.key || 'Key unknown');
        const input = document.createElement('input');
        input.dataset.versionInput = access.operation;
        input.placeholder = access.role === 'Read' ? 'Read version' : 'Committed version';
        input.maxLength = 80;
        input.autocomplete = 'off';
        label.append(input);
        form.append(label);
        return { id, access, input };
    }

    function modeledOperation(resource, { id, access, input }) {
        return {
            id, access, role: access.role, key: access.key, namespace: 'Modeled database', table: resource.name,
            committed: !access.transaction?.some(s => s.role === 'ROLLBACK') && !!input.value.trim(),
            version: input.value.trim(), origin: 'Simulated · supplied versions'
        };
    }

    function reachedChecks() {
        const recording = V.currentState()?.activeRecording;
        return recording ? M.guardHits(V.participation(), recording, V.currentSnapshotId()) : null;
    }

    function checkEvidence(body, gate, snapId, observed) {
        const { check } = gate;
        const block = V.mkEl('div', 'organism-flow-block organism-flow-lane');
        block.dataset.guardRule = check.rule;
        const spans = observed?.get(gate.id) || [];
        const origin = spans.length ? 'Reached · recorded' : observed ? 'Code context · no matching span' : 'Source code';
        block.dataset.guardOrigin = spans.length ? 'recorded' : 'code';
        block.append(V.mkEl('strong', '', origin + ' · ' + check.kind),
            V.factButton(M.fact('Predicate · ' + check.condition, check.source), snapId),
            V.mkEl('span', 'arch-muted', 'Category inferred from the predicate name. The rejection exits this body.'));
        for (const span of spans) {
            const row = V.mkButton('Recorded check · ' + span.spanKey, () => {
                V.pausePlayback();
                V.seekTo(span.startOffsetMs);
                V.inspectMember(null, 'span', { ...span, id: span.spanKey });
            });
            row.dataset.guardSpan = span.spanKey;
            block.append(row);
        }
        const refusal = V.factButton(M.fact('Reject → ' + check.rejection.role, check.rejection.source), snapId);
        refusal.dataset.rejection = check.rule;
        block.append(refusal);
        if (gate.next) block.append(V.followOperation(gate.next, 'Accept → ' + gate.next.label));
        else if (check.continuation) block.append(V.factButton(M.fact('Accept → ' +
            check.continuation.role, check.continuation.source), snapId));
        else block.append(V.mkEl('span', 'arch-muted', 'Further operations unknown.'));
        body.append(block);
    }

    function portChecks(entry, snapId) {
        const gates = entry.gates || [];
        const section = V.mkSection('Protection at this port', gates.length, true);
        const observed = reachedChecks();
        section.body.dataset.portChecks = String(gates.length);
        const scope = !V.visibleModel.anatomy.sites?.checks ? 'Check analysis unavailable in this snapshot.' :
            entry.boundary.registration && !entry.boundary.participant && !entry.boundary.inline ?
                'The local handler could not be resolved.' :
                'Scope limited to recognized early exits in the straight-line prefix of the local body. Middleware and indirect checks are unknown.';
        section.body.append(V.mkEl('p', 'arch-muted', (gates.length ? 'Source order. ' :
            'No check located for this operation. ') + scope));
        for (const [i, gate] of gates.entries()) {
            section.body.append(V.followOperation(gate, (i + 1) + ' · ' + gate.mechanism + ' · ' + gate.check.rule));
            checkEvidence(section.body, gate, snapId, observed);
        }
        V.inspectorBody.append(section.details);
    }

    function upstream(body, fn) {
        const { callers, inputs } = V.participation().exchange;
        for (const port of inputs.get(fn.id) || []) body.append(V.followOperation(port, 'Entry → ' + port.label));
        for (const caller of callers.get(fn.id) || []) body.append(V.followOperation(caller, 'Possible caller · ' + caller.label));
    }

    function renderExchange(entry, snapId) {
        const { peer, boundary, points } = entry;
        const { direction, format, request, participant } = boundary;
        const head = points[0], inbound = direction === 'inbound';
        const local = head.home?.name || 'Local endpoint';
        /** An inbound signal that answers no local request starts the path here. */
        const fromSource = inbound && !request;
        const card = V.mkEl('div', 'organism-hero-card organism-flow-block organism-system-card');
        card.dataset.exchangeDirection = direction;
        card.append(V.mkEl('strong', '', inbound ? peer + ' → ' + local : local + ' → ' + peer),
            V.factRow(request ? 'Returned data' : 'Format', format));
        appendDeclaredData(card, boundary, snapId);
        appendContracts(card, boundary, snapId);
        appendRequestAndReplies(card, peer, boundary);
        appendProjectBus(card, boundary);
        if (fromSource) appendFirstReceiver(card, points, local);
        if (participant) appendParticipant(card, participant, fromSource, snapId);
        else if (fromSource) appendFirstSite(card, boundary, head, snapId);
        V.inspectorBody.append(card);
        portChecks(entry, snapId);
    }

    function appendDeclaredData(card, boundary, snapId) {
        if (boundary.requestKind || boundary.request) card.append(V.factRow('Initiated by', boundary.initiator || 'Unknown'));
        if (boundary.input) card.append(V.factRow('Declared input', boundary.input));
        const type = boundary.declaration;
        if (!type) return;
        const link = V.factButton(M.fact('Local declaration · ' + type.name, type.source), snapId);
        link.dataset.exchangeType = type.name;
        card.append(link);
        for (const member of type.members) card.append(V.factButton(M.fact(member.role, member.source), snapId));
    }

    function appendContracts(card, boundary, snapId) {
        const { signature, contract, format, responseOperation } = boundary;
        if (signature) card.append(V.factButton(M.fact(signature.pattern + ' · ' + signature.request + ' → ' +
            signature.response, signature.source), snapId));
        if (contract) card.append(V.factButton(M.fact('Contract · ' + format, contract), snapId));
        if (responseOperation) card.append(V.factRow('Response operation', responseOperation));
    }

    function appendRequestAndReplies(card, peer, boundary) {
        const { opaque, request, replies, requestKind } = boundary;
        if (opaque) card.append(V.mkEl('p', 'arch-muted',
            'Route ends at ' + peer + '. The implementation is opaque. A response here describes the local contract.'));
        if (request) card.append(V.followOperation(request, 'Request → ' + request.label));
        for (const reply of replies) card.append(V.followOperation(reply, 'Response → ' + reply.boundary.format));
        if (requestKind && !replies.length) card.append(V.factRow('Response', 'Return operation unknown'));
    }

    function appendProjectBus(card, boundary) {
        const { hub } = boundary;
        if (!hub) return;
        card.append(V.mkEl('p', 'arch-muted', 'The project bus groups possible routes by subject. The external broker carries messages. A connection identifies a client endpoint. Delivery is unknown.'));
        const button = V.mkButton('Project bus · ' + hub.displayName, () => V.inspectMember(null, 'messageBus', hub));
        button.dataset.projectBus = hub.id;
        card.append(button);
        for (const connection of boundary.connections || []) {
            card.append(V.followOperation(connection, 'Connection in project · ' + connection.peer));
        }
    }

    function appendFirstReceiver(card, points, local) {
        const handler = points.find(p => p.role === 'Handler');
        card.append(V.factRow('First local receiver', handler ? handler.home?.name + ' · ' + handler.label :
            local + ' · handler unknown'));
    }

    function appendParticipant(card, participant, fromSource, snapId) {
        const path = V.participation().paths.get(participant.id);
        if (path) card.append(V.followOperation(path, (fromSource ? 'Explore from source → ' : 'Upstream · ') + participant.name));
        else card.append(V.factButton(M.symbol(participant), snapId));
        if (!fromSource) upstream(card, participant);
    }

    function appendFirstSite(card, boundary, head, snapId) {
        if (boundary.path) card.append(V.followOperation(boundary.path, 'Explore from source → ' + boundary.operation));
        card.append(V.factButton(M.fact('First known site', head.source), snapId));
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
