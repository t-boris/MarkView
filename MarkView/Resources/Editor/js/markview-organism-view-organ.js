// Code Organism view: the organ and group inspectors.
(function (V, M) {
    'use strict';

    if (!V) return;

    V.renderOrganInspector = renderOrganInspector;
    V.renderGroupsOverview = renderGroupsOverview;

    function renderOrganInspector(group) {
        const detail = M.atlasAnatomy(V.visibleModel, V.visibleIdx, group);
        V.inspectorBody.append(organHero(group, detail));
        V.inspectorBody.append(organActions(group));
        V.whyHere(detail.evidence);
        V.renderAtlasCounts(group.id);
        V.systemParticipation(detail);

        const at = M.memberAt(V.visibleIdx);
        const homes = M.organOwners(V.visibleModel.anatomy.organGroups);
        V.renderMessageLinks(site => (homes.get(at(site)) || homes.get(site.moduleId))?.id === group.id);
        appendOrganMembers(group, detail);
        appendOrganProposals(detail);
        appendOrganPorts(group, detail);
        appendOrganRelations(group, detail);
    }

    function organHero(group, detail) {
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.dataset.organId = group.id;
        const paths = group.paths || [];
        hero.append(V.mkEl('span', 'organism-kind-pill', 'Organ · ' + M.boundaryOrigin(group)));
        if (group.runtimeSystem) hero.append(V.mkEl('div', 'organism-hit-sub', group.runtimeSystem));
        hero.append(V.mkEl('h4', '', group.name));
        const body = window['MVOrganismScene'].kit.organBody(V.visibleModel,group);
        if (body) {
            const flow = V.mkEl('div','organism-hit-sub');
            flow.append(V.mkEl('span','',body.inputs + ' inbound'), ' → ',
                V.mkEl('span','',body.outputs + ' outbound'));
            flow.title = 'Cross-organ links and external exchanges. Bidirectional links count on each side.';
            hero.append(flow);
        }
        appendOrganSummaries(hero, group, detail);
        appendOrganInterfaces(hero, paths, detail);
        const basis = 'Member paths';
        const previewPaths = paths.length > 6 ? paths.slice(0, 6).join(' + ') + ' +' + (paths.length - 6) + ' more' : paths.join(' + ');
        hero.append(V.mkEl('div', 'arch-path', basis + ' · ' + previewPaths));
        const unitLabel = detail.modules.length
            ? V.countLabel(detail.modules.length, 'module', 'modules')
            : V.countLabel(detail.files.length, 'file', 'files');
        hero.append(V.mkEl('div', 'organism-hit-sub', unitLabel +
            ' · ' + V.countLabel(detail.cells.length, 'cell', 'cells') + ' · ' + V.countLabel(detail.ports.length, 'port', 'ports')));
        return hero;
    }

    function heroSummary(text) {
        return V.mkEl('p', 'organism-hero-summary', text);
    }

    /** The first three names, with a mark when there are more. */
    function firstThree(items, name) {
        return items.slice(0, 3).map(name).join(', ') + (items.length > 3 ? '…' : '');
    }

    function appendOrganSummaries(hero, group, detail) {
        const fallback = detail.entries.length ? 'Provides entry points ' + detail.entries.map(ep => ep.name).join(', ') + '.'
            : 'Responsibility unresolved. No entry point identified.';
        hero.append(heroSummary((group.evidence && group.evidence.responsibility) || fallback));
        const api = detail.roles.filter(r => r.name === 'Public method');
        if (api.length) hero.append(heroSummary('Public interfaces · ' + firstThree(api, r => r.label)));
        if (detail.jobs.length) hero.append(heroSummary('State effects · ' + detail.jobs.map(j => j.name).join(', ')));
    }

    function appendOrganInterfaces(hero, paths, detail) {
        if (paths.length > 1) {
            const filesByPath = new Map((detail.files || []).map(f => [f.filePath, f]));
            const folderPaths = paths.filter(path => !filesByPath.has(path));
            for (const path of folderPaths) {
                const matched = detail.modules.filter(m => M.isPathInFolder(m.modulePath, path)).map(m => m.modulePath);
                hero.append(V.factRow(path, matched.join(', ') || 'Filtered'));
            }
        }
        const messaging = detail.ports.filter(port => port.target.kind === 'messageSubject');
        if (messaging.length) hero.append(heroSummary('Message interfaces · ' + firstThree(messaging, port => port.title)));
    }

    function organActions(group) {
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
            const edit = V.mkButton('Edit boundaries' + (count ? ' · ' + count + ' to review' : ''), () => V.editBoundaries(group));
            edit.dataset.boundary = 'edit';
            actions.append(edit);
        }
        return actions;
    }

    /** A titled list of the organ inspector; an empty one is left out unless `empty` says what to show. */
    function organSection(title, items, row, empty = '', open = true) {
        if (!items.length && !empty) return;
        const sec = V.mkSection(title, items.length || '', open);
        if (!items.length) sec.body.append(V.mkEl('p', 'arch-muted organism-tip', empty));
        items.forEach(item => sec.body.append(row(item)));
        V.inspectorBody.append(sec.details);
    }

    function organMember(group, kind, item, { name, badge, sub }) {
        const row = V.hitRow(name, badge, sub, '', () => V.inspectMember(group.id, kind, item));
        row.dataset.memberKind = kind;
        row.dataset.memberId = item.id;
        return row;
    }

    function organFileRow(group, file) {
        return organMember(group, 'file', file, { name: file.name, badge: 'File', sub: file.filePath });
    }

    function organCellRow(group, cell) {
        const systems = V.cellSystems(cell).filter(id => V.overlays.has(id)).map(id => V.layerNames[id]);
        return organMember(group, 'atlasCell', cell, {
            name: cell.name,
            badge: V.countLabel(cell.files.length, 'file', 'files'),
            sub: [...systems, cell.responsibility].join(' · ')
        });
    }

    function appendOrganMembers(group, detail) {
        organSection('Manifests', detail.manifests, file => organFileRow(group, file));
        const assigned = new Set(V.currentState().model.boundaries?.assignedMembers || []);
        organSection('Modules', detail.modules, mod => organMember(group, 'module', mod, {
            name: mod.name, badge: mod.primaryLanguage,
            sub: mod.modulePath + (assigned.has(mod.id) ? ' · Project-defined' : ' · Inferred')
        }));
        organSection('Cells', detail.cells, cell => organCellRow(group, cell), 'No cells identified.');
        organSection('Source files', detail.files, file => organFileRow(group, file), '', false);
        organSection('Cooperating operations', detail.jobs, job => V.jobRow(job, group.id));
    }

    function appendOrganProposals(detail) {
        for (const proposal of detail.proposals) {
            const sec = V.mkSection(proposal.title, 'Heuristic', false);
            sec.body.append(V.factRow('Before', proposal.before.join(' | ')), V.factRow('After', proposal.after.join(' | ')),
                heroSummary(proposal.reason));
            V.whyHere(proposal.facts, sec.body);
            V.inspectorBody.append(sec.details);
        }
    }

    const PORT_SECTIONS = [['Inputs and entry points', 'inbound'], ['Outputs', 'outbound'],
        ['Bidirectional ports', 'bidirectional']];

    function organPortRow(group, port, direction) {
        return organMember(group, 'organPort', port,
            { name: port.title, badge: V.directionLabel(direction), sub: port.site ? port.site.filePath : '' });
    }

    function appendOrganPorts(group, detail) {
        for (const [title, direction] of PORT_SECTIONS) {
            organSection(title, detail.ports.filter(p => p.direction === direction),
                p => organPortRow(group, p, direction),
                direction === 'bidirectional' ? '' : 'None identified.');
        }
    }

    function organStateRow(group, item) {
        return item.peerName ?
            organMember(group, 'externalExchange', item, { name: item.peerName, badge: 'Storage', sub: item.summary }) :
            organMember(group, 'atlasRole', item, { name: item.label, badge: 'Package map', sub: item.site.filePath });
    }

    function appendOrganRelations(group, detail) {
        const state = detail.roles.filter(r => r.name === 'Owned state');
        organSection('State', [...state, ...detail.state], item => organStateRow(group, item),
            'No storage identified. In-process state is unknown.');
        organSection('Neighbors', detail.neighbors, peer => V.hitRow(peer.name, 'Organ', peer.paths.join(', '), '',
            () => V.selectOrgan(peer.id, group.id)), 'No neighboring organ identified.');
        organSection('Static dependencies', detail.dependencies,
            dep => organMember(group, dep.kind, dep.item, { name: dep.title, badge: 'Import', sub: '' }), '', false);
        organSection('Internal connections', detail.links, link => organMember(group, link.kind, link.item,
            { name: link.title, badge: link.kind === 'vessel' ? 'Modules' : 'Files', sub: '' }), '', false);
    }

    /** Buses and organs of the model, at the top of the overview. */
    function renderGroupsOverview() {
        const anatomy = V.visibleModel && V.visibleModel.anatomy;
        if (!anatomy || !V.visibleIdx) return;
        const dark = V.isDark();
        appendMessageBuses(anatomy.messageBuses || [], dark);
        appendOrganList(anatomy, dark);
    }

    function appendCardSection(title, count, cards, tip) {
        const sec = V.mkSection(title, count, true);
        if (tip) sec.body.append(V.mkEl('p', 'arch-muted organism-tip', tip));
        const list = V.mkEl('div', 'organism-card-list');
        list.append(...cards);
        sec.body.append(list);
        V.inspectorBody.append(sec.details);
    }

    function messageBusRow(bus, color) {
        return V.hitRow(
            bus.displayName || bus.id,
            V.countLabel((bus.subjects || []).length, 'subject', 'subjects'),
            V.countLabel((bus.moduleIds || []).length, 'module', 'modules') + ' · ' + V.countLabel((bus.deliveries || []).length, 'possible delivery', 'possible deliveries'),
            color,
            function () { V.selectAndInspect({ kind: 'messageBus', id: bus.id, item: bus }, { focusCamera: true }); }
        );
    }

    function appendMessageBuses(buses, dark) {
        if (!buses.length) return;
        const ps = M.protocolStyle('messageBus', dark);
        appendCardSection('Message buses', buses.length, buses.map(bus => messageBusRow(bus, ps.color)));
    }

    function organCountBadge(g) {
        const modCount = (g.moduleIds || []).length;
        if (modCount) return V.countLabel(modCount, 'module', 'modules');
        return V.countLabel((g.fileIds || g.evidence?.fileIds || []).length, 'file', 'files');
    }

    function organCardRow(anatomy, g, dark) {
        const systems = new Set();
        (g.moduleIds || []).forEach(function (/** @type {string} */ id) {
            const organ = anatomy.organs && anatomy.organs[id];
            if (organ) systems.add(M.systemPalette(organ.system, dark).label);
        });
        const pathSummary = (g.paths || []).slice(0, 3).join(', ')
            + ((g.paths || []).length > 3 ? ' +' + ((g.paths || []).length - 3) + ' more' : '');
        const subParts = [M.boundaryOrigin(g), pathSummary, Array.from(systems).join(', ')].filter(Boolean);
        const row = V.hitRow(
            g.name,
            organCountBadge(g),
            subParts.join(' · '),
            '',
            function () { V.selectOrgan(g.id); }
        );
        row.dataset.organId = g.id;
        return row;
    }

    function appendOrganList(anatomy, dark) {
        const groups = (anatomy.organGroups || []).filter(g => (g.moduleIds || []).length || (g.fileIds || []).length);
        if (!groups.length) return;
        const largestFirst = groups.slice().sort(function (/** @type {any} */ a, /** @type {any} */ b) {
            const au = a.id === 'organ:unassigned' ? 1 : 0;
            const bu = b.id === 'organ:unassigned' ? 1 : 0;
            if (au !== bu) return au - bu;
            const aSize = (a.moduleIds || []).length || (a.fileIds || []).length;
            const bSize = (b.moduleIds || []).length || (b.fileIds || []).length;
            return bSize - aSize;
        });
        appendCardSection('Organs', groups.length, largestFirst.map(g => organCardRow(anatomy, g, dark)),
            'An organ is the modules of one component. They stay together, whatever system each belongs to.');
    }
})(window['MVOrganismView'], window['MVOrganism']);
