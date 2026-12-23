// Code Organism view: the boundary editor and the organ and group inspectors.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.editBoundaries = editBoundaries;
    V.renderOrganInspector = renderOrganInspector;
    V.renderGroupsOverview = renderGroupsOverview;

    // The native preview already contains the resolved groups. Keep the form local,
    // and apply only the token of the exact result currently on screen.
    /** @type {any} */ V.boundaryEditor = null;

    function editBoundaries(group) {
        const st = V.currentState(), model = st.model, data = model.boundaries;
        const groups = model.anatomy.organGroups, idx = M.indexModel(model);
        const source = groups.find(g => g.id === group.id);
        const panel = V.mkEl('section', 'organism-boundaries');
        const editor = { panel, group: group.id, token: data.token, update };
        V.boundaryEditor = editor;
        const button = (label, key, action) => {
            const b = V.mkButton(label, action);
            b.dataset.boundary = key;
            return b;
        };
        const line = text => V.mkEl('div', 'organism-hit-sub', text);
        const close = () => {
            V.boundaryEditor = null;
            V.renderInspector();
            V.inspectorBody.scrollTop = 0;
        };
        const back = button('← ' + group.name, 'cancel', close);
        panel.append(back, V.mkEl('h4', '', 'Project boundaries'), line(data.document.snapshotId),
            line('Move a whole module or a behavioral cell. Pinned cells keep their own home and source addresses.'));
        if (V.isFolderFiltered) panel.append(line('This preview includes the entire repository.'));
        const form = V.mkEl('div', 'organism-boundary-form');
        const result = V.mkEl('div', 'organism-boundary-result');
        result.setAttribute('aria-live', 'polite');
        const notice = V.mkEl('div', 'organism-error-text');
        notice.setAttribute('role', 'alert');
        const choices = (label, key, items) => {
            const select = document.createElement('select');
            select.className = 'organism-select';
            select.dataset.boundary = key;
            select.setAttribute('aria-label', label);
            for (const [id, title] of items) select.add(new Option(title, id));
            return select;
        };
        const options = [['rename', 'Rename'], ['split', 'Split into a new organ'],
            ['merge', 'Merge into another organ'], ['move', 'Move modules'], ['cell', 'Move cells'],
            ['share', 'Extract shared component']];
        const kind = choices('Change', 'kind', options);
        const fields = V.mkEl('div', 'organism-boundary-form');
        const others = groups.filter(g => g.id !== group.id);
        const describe = g => [g.id, g.name + ' · ' + g.paths.join(', ')];
        const target = choices('Destination organ', 'target', others.map(describe));
        const name = document.createElement('input');
        name.className = 'organism-select';
        name.maxLength = 100;
        name.dataset.boundary = 'name';
        name.setAttribute('aria-label', 'Organ name');
        const selected = new Set();
        const assigned = new Set(data.assignedMembers);
        const memberList = V.mkEl('div', 'organism-boundary-form');
        const cellList = V.mkEl('div', 'organism-boundary-form');
        const chosenFunctions = new Set();
        const functionLabel = fn => (fn.qualifiedName || fn.name) + ' · ' + fn.filePath;
        const memberLabel = id => idx.functionsById.has(id) ? functionLabel(idx.functionsById.get(id)) :
            idx.modulesById.get(id)?.modulePath || id;
        for (const cell of M.atlasAnatomy(model, idx, source).cells) {
            if (!cell.functions.length) continue;
            const row = V.mkEl('label', 'organism-boundary-member');
            const check = document.createElement('input');
            check.type = 'checkbox';
            check.value = cell.id;
            check.dataset.cell = cell.name;
            check.addEventListener('change', () => {
                for (const fn of cell.functions) {
                    if (check.checked) chosenFunctions.add(fn.id);
                    else chosenFunctions.delete(fn.id);
                }
            });
            const content = V.mkEl('div');
            content.append(V.mkEl('strong', '', cell.name));
            for (const fn of cell.functions) content.append(line(functionLabel(fn) +
                (assigned.has(fn.id) ? ' · Project-defined' : ' · Follows module')));
            row.append(check, content);
            cellList.append(row);
        }
        if (!cellList.childElementCount) cellList.append(line('No function-backed cells in this organ.'));
        for (const id of source.moduleIds) {
            const row = V.mkEl('label', 'organism-boundary-member');
            const check = document.createElement('input');
            check.type = 'checkbox';
            check.value = id;
            check.addEventListener('change', () => check.checked ? selected.add(id) : selected.delete(id));
            const content = V.mkEl('div');
            const origin = assigned.has(id) ? 'Project-defined · inferred in ' : 'Inferred · ';
            content.append(V.mkEl('strong', '', idx.modulesById.get(id).modulePath),
                line(origin + data.inferredHomes[id]), line((idx.filesByModule.get(id) || []).map(f => f.name).join(', ')));
            row.append(check, content);
            memberList.append(row);
        }
        const refresh = () => {
            fields.replaceChildren();
            notice.textContent = '';
            if (['rename', 'split', 'share'].includes(kind.value)) {
                name.value = kind.value === 'rename' ? group.name : '';
                name.placeholder = kind.value === 'share' ? 'Shared component name' : 'Organ name';
                fields.append(name);
            } else fields.append(line('Destination'), target);
            if (kind.value === 'cell') fields.append(line('Choose cells'), cellList);
            else if (['split', 'share', 'move'].includes(kind.value)) fields.append(line('Choose modules'), memberList);
            else fields.append(line('Members · ' + [...source.moduleIds, ...(source.functionIds || [])].map(memberLabel).join(', ')));
        };
        kind.addEventListener('change', refresh);
        refresh();
        let requested = '', previous = '', waiting = false;
        function preview(label, edit) {
            if (waiting) return;
            requested = label;
            previous = V.currentState().boundaryPreview?.token;
            waiting = true;
            notice.textContent = '';
            form.hidden = true;
            result.replaceChildren(line('Calculating changes…'));
            V.inspectorBody.scrollTop = 0;
            A.post('organismBoundaryPreview', { snapshotId: model.snapshotId, token: data.token, ...edit });
        }
        const submit = button('Preview changes', 'preview', () => {
            const action = kind.value;
            if (['rename', 'split', 'share'].includes(action) && (!name.value.trim() ||
                (action === 'rename' && name.value.trim() === source.name))) {
                notice.textContent = 'Enter a new name.';
            } else if (['merge', 'move', 'cell'].includes(action) && !target.value) {
                notice.textContent = 'Choose another organ as the destination.';
            } else if (action === 'cell' && !chosenFunctions.size) {
                notice.textContent = 'Choose at least one cell.';
            } else if (['split', 'share', 'move'].includes(action) && !selected.size) {
                notice.textContent = 'Choose at least one module.';
            } else if (action === 'split' && selected.size === source.moduleIds.length) {
                notice.textContent = 'A split needs at least one module on each side.';
            } else preview(kind.selectedOptions[0].text, { kind: action === 'cell' ? 'move' : action,
                source: source.id, name: name.value.trim(), target: target.value,
                members: Array.from(action === 'cell' ? chosenFunctions : selected) });
        });
        submit.classList.add('organism-primary-btn');
        form.append(kind, fields, submit);
        const rules = data.document.rules;
        if (rules.length) form.append(V.mkEl('h4', '', 'Saved rules · ' + rules.length));
        const reviews = id => data.reviews.filter(item => item.ruleId === id);
        for (const rule of rules.slice().sort((a, b) => reviews(b.id).length - reviews(a.id).length)) {
            const card = V.mkEl('div', 'organism-boundary-rule');
            const destination = groups.find(g => g.id === rule.target)?.name || rule.name;
            const kindLabel = rule.kind === 'move' && rule.members.some(id => id.startsWith('fn:')) ? 'cell' : rule.kind;
            const title = options.find(o => o[0] === kindLabel)?.[1] + ' · ' + destination;
            card.append(V.mkEl('strong', '', title), line(rule.kind === 'rename' ? rule.target :
                rule.members.map(memberLabel).join(', ')));
            for (const issue of reviews(rule.id)) {
                const items = issue.isTarget ? groups.map(describe) : issue.reference.startsWith('fn:') ?
                    model.functions.filter(fn => !assigned.has(fn.id)).map(fn => [fn.id, functionLabel(fn)]) :
                    model.modules.filter(m => !assigned.has(m.id)).map(m => [m.id, m.modulePath]);
                const score = item => Number(issue.candidates.includes(item[0]));
                items.sort((a, b) => score(b) - score(a));
                const select = choices('Replacement for ' + issue.reference, 'replacement',
                    [['', 'Choose a replacement…'], ...items.map(item => [item[0], (score(item) ? 'Candidate · ' : '') + item[1]])]);
                const fix = button('Preview replacement', 'repair', () => preview('Repair · ' + issue.reference, {
                    kind: 'repair', ruleId: rule.id, source: issue.reference, target: select.value
                }));
                fix.disabled = true;
                select.addEventListener('change', () => { fix.disabled = !select.value; });
                card.append(line((issue.candidates.length > 1 ? 'Ambiguous' : 'Missing') + ' · ' + issue.reference), select, fix);
            }
            card.append(button('Remove rule…', 'remove', () => preview('Remove · ' + title, { kind: 'remove', ruleId: rule.id })));
            form.append(card);
        }
        function update() {
            const state = V.currentState(), change = state.boundaryPreview;
            if (state.error) {
                waiting = false;
                form.hidden = false;
                notice.textContent = state.error;
                result.replaceChildren();
                return;
            }
            if (!waiting || !change || change.token === previous) return;
            waiting = false;
            result.replaceChildren(V.mkEl('h4', '', requested));
            const diff = M.boundaryImpact(model, change.groups);
            const section = (title, rows) => {
                const box = V.mkSection(title, rows.length, true);
                if (!rows.length) box.body.append(line('No changes'));
                for (const row of rows) {
                    const card = V.mkEl('div', 'organism-boundary-rule');
                    if (row.title) card.append(V.mkEl('strong', '', row.title));
                    card.append(line('Before · ' + row.before), V.mkEl('div', '', 'After · ' + row.after));
                    box.body.append(card);
                }
                result.append(box.details);
            };
            section('Membership', diff.members);
            section('Connections', diff.connections);
            result.append(line('References needing review · ' + data.reviews.length + ' → ' + change.reviews.length));
            const apply = button('Apply', 'apply', () => {
                apply.disabled = true;
                A.post('organismBoundaryApply', { snapshotId: model.snapshotId, token: change.token });
            });
            apply.classList.add('organism-primary-btn');
            result.append(button('Edit again', 'again', () => {
                form.hidden = false;
                result.replaceChildren();
            }), apply);
        }
        panel.append(notice, form, result);
        V.renderInspector();
        V.inspectorBody.scrollTop = 0;
        kind.focus();
    }

    function renderOrganInspector(group) {
        const detail = M.atlasAnatomy(V.visibleModel, V.visibleIdx, group);
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.dataset.organId = group.id;
        const paths = group.paths || [];
        const folderOnly = !detail.entries.length && !detail.manifests.length;
        const basis = group.projectDefined ? 'Member paths' : paths.length > 1 ? 'Matching feature folders' : 'Common folder';
        hero.append(V.mkEl('span', 'organism-kind-pill', 'Organ · ' + M.boundaryOrigin(group) +
            (folderOnly && !group.projectDefined ? ' · Folder-based suggestion' : '')));
        hero.append(V.mkEl('h4', '', group.name));
        const fallback = detail.entries.length ? 'Provides entry points ' + detail.entries.map(ep => ep.name).join(', ') + '.'
            : 'Responsibility unresolved. No entry point identified.';
        hero.append(V.mkEl('p', 'organism-hero-summary', (group.evidence && group.evidence.responsibility) || fallback));
        const messaging = detail.ports.filter(port => port.target.kind === 'messageSubject');
        const api = detail.roles.filter(r => r.name === 'Public method');
        if (api.length) hero.append(V.mkEl('p', 'organism-hero-summary', 'Public interfaces · ' +
            api.slice(0, 3).map(r => r.label).join(', ') + (api.length > 3 ? '…' : '')));
        if (detail.jobs.length) hero.append(V.mkEl('p', 'organism-hero-summary',
            'State effects · ' + detail.jobs.map(j => j.name).join(', ')));
        if (paths.length > 1) {
            for (const path of paths) hero.append(V.factRow(path, detail.modules.filter(m =>
                M.isPathInFolder(m.modulePath, path)).map(m => m.modulePath).join(', ') || 'Filtered'));
        }
        if (messaging.length) {
            hero.append(V.mkEl('p', 'organism-hero-summary', 'Message interfaces · ' +
                messaging.slice(0, 3).map(port => port.title).join(', ') + (messaging.length > 3 ? '…' : '')));
        }
        hero.append(V.mkEl('div', 'arch-path', basis + ' · ' + paths.join(' + ')));
        hero.append(V.mkEl('div', 'organism-hit-sub', V.countLabel(detail.modules.length, 'module', 'modules') +
            ' · ' + V.countLabel(detail.cells.length, 'cell', 'cells') + ' · ' + V.countLabel(detail.ports.length, 'port', 'ports')));
        V.inspectorBody.append(hero);

        const actions = V.mkEl('div', 'organism-action-row');
        const toggle = V.mkButton(V.cutawayId ? 'Close cutaway' : 'Open cutaway', () => {
            if (V.cutawayId) V.closeCutaway(); else V.openCutaway(group);
        }, 'arch-btn organism-primary-btn');
        toggle.dataset.organismControl = V.cutawayId ? 'close-cutaway' : 'open-cutaway';
        actions.append(toggle, V.mkButton('Show only this organ', () => {
            V.dismissCutaway();
            V.pinOrgan(group);
        }));
        const st = V.currentState();
        if (st.model.boundaries && !st.activeRecording && !st.comparison) {
            const count = st.model.boundaries.reviews.length;
            const edit = V.mkButton('Edit boundaries' + (count ? ' · ' + count + ' to review' : ''), () => editBoundaries(group));
            edit.dataset.boundary = 'edit';
            actions.append(edit);
        }
        V.inspectorBody.append(actions);
        V.whyHere(detail.evidence);
        V.renderAtlasCounts(group.id);
        V.systemParticipation(detail);

        function section(title, items, row, empty = '', open = true) {
            if (!items.length && !empty) return;
            const sec = V.mkSection(title, items.length || '', open);
            if (!items.length) sec.body.append(V.mkEl('p', 'arch-muted organism-tip', empty));
            items.forEach(item => sec.body.append(row(item)));
            V.inspectorBody.append(sec.details);
        }
        function member(kind, item, name, badge, sub) {
            const row = V.hitRow(name, badge, sub, '', () => V.inspectMember(group.id, kind, item));
            row.dataset.memberKind = kind;
            row.dataset.memberId = item.id;
            return row;
        }
        const at = M.memberAt(V.visibleIdx);
        const homes = M.organOwners(V.visibleModel.anatomy.organGroups);
        V.renderMessageLinks(site => (homes.get(at(site)) || homes.get(site.moduleId))?.id === group.id);
        section('Manifests', detail.manifests, file => member('file', file, file.name, 'File', file.filePath));
        const assigned = new Set(st.model.boundaries?.assignedMembers || []);
        section('Modules', detail.modules, mod => member('module', mod, mod.name, mod.primaryLanguage,
            mod.modulePath + (assigned.has(mod.id) ? ' · Project-defined' : ' · Inferred')));
        section('Cells', detail.cells, cell => member('atlasCell', cell, cell.name,
            V.countLabel(cell.files.length, 'file', 'files'),
            [...V.cellSystems(cell).filter(id => V.overlays.has(id)).map(id => V.layerNames[id]), cell.responsibility].join(' · ')),
            'No cells identified.');
        section('Source files', detail.files, file => member('file', file, file.name, 'File', file.filePath), '', false);
        section('Cooperating operations', detail.jobs, job => V.jobRow(job, group.id));
        for (const proposal of detail.proposals) {
            const sec = V.mkSection(proposal.title, 'Heuristic', false);
            sec.body.append(V.factRow('Before', proposal.before.join(' | ')), V.factRow('After', proposal.after.join(' | ')),
                V.mkEl('p', 'organism-hero-summary', proposal.reason));
            V.whyHere(proposal.facts, sec.body);
            V.inspectorBody.append(sec.details);
        }
        function ports(title, direction) {
            section(title, detail.ports.filter(p => p.direction === direction),
                p => member('organPort', p, p.title, V.directionLabel(direction), p.site ? p.site.filePath : ''),
                direction === 'bidirectional' ? '' : 'None identified.');
        }
        ports('Inputs and entry points', 'inbound');
        ports('Outputs', 'outbound');
        ports('Bidirectional ports', 'bidirectional');
        const state = detail.roles.filter(r => r.name === 'Owned state');
        section('State', [...state, ...detail.state], item => item.peerName ?
            member('externalExchange', item, item.peerName, 'Storage', item.summary) :
            member('atlasRole', item, item.label, 'Package map', item.site.filePath),
            'No storage identified. In-process state is unknown.');
        section('Neighbors', detail.neighbors, peer => V.hitRow(peer.name, 'Organ', peer.paths.join(', '), '',
            () => V.selectOrgan(peer.id, group.id)), 'No neighboring organ identified.');
        section('Static dependencies', detail.dependencies, dep => member(dep.kind, dep.item, dep.title, 'Import', ''), '', false);
        section('Internal connections', detail.links, link => member(link.kind, link.item, link.title,
            link.kind === 'vessel' ? 'Modules' : 'Files', ''), '', false);
    }

    /** Buses and organs of the model, at the top of the overview. */
    function renderGroupsOverview() {
        const anatomy = V.visibleModel && V.visibleModel.anatomy;
        if (!anatomy || !V.visibleIdx) return;
        const dark = V.isDark();
        const buses = anatomy.messageBuses || [];
        if (buses.length) {
            const ps = M.protocolStyle('messageBus', dark);
            const sec = V.mkSection('Message buses', buses.length, true);
            const list = V.mkEl('div', 'organism-card-list');
            buses.forEach(function (/** @type {any} */ bus) {
                list.append(V.hitRow(
                    bus.displayName || bus.id,
                    V.countLabel((bus.subjects || []).length, 'subject', 'subjects'),
                    V.countLabel((bus.moduleIds || []).length, 'module', 'modules') + ' · ' + V.countLabel((bus.deliveries || []).length, 'possible delivery', 'possible deliveries'),
                    ps.color,
                    function () { V.selectAndInspect({ kind: 'messageBus', id: bus.id, item: bus }, { focusCamera: true }); }
                ));
            });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }
        const groups = (anatomy.organGroups || []).filter(g => g.moduleIds.length);
        if (groups.length) {
            const sec = V.mkSection('Organs', groups.length, true);
            sec.body.append(V.mkEl('p', 'arch-muted organism-tip', 'An organ is the modules of one component. They stay together, whatever system each belongs to.'));
            const list = V.mkEl('div', 'organism-card-list');
            groups.slice().sort(function (/** @type {any} */ a, /** @type {any} */ b) { return (b.moduleIds || []).length - (a.moduleIds || []).length; })
                .forEach(function (/** @type {any} */ g) {
                    const systems = new Set();
                    (g.moduleIds || []).forEach(function (/** @type {string} */ id) {
                        const organ = anatomy.organs && anatomy.organs[id];
                        if (organ) systems.add(M.systemPalette(organ.system, dark).label);
                    });
                    const row = V.hitRow(
                        g.name,
                        V.countLabel((g.moduleIds || []).length, 'module', 'modules'),
                        M.boundaryOrigin(g) + ' · ' + (g.paths || []).join(', ') + ' · ' + Array.from(systems).join(', '),
                        '',
                        function () { V.selectOrgan(g.id); }
                    );
                    row.dataset.organId = g.id;
                    list.append(row);
                });
            sec.body.append(list);
            V.inspectorBody.append(sec.details);
        }
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
