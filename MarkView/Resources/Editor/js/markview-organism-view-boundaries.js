// Code Organism view: the editor of project boundaries (organs and what belongs to them).
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.editBoundaries = editBoundaries;

    // The native preview already contains the resolved groups. Keep the form local,
    // and apply only the token of the exact result currently on screen.
    /** @type {any} */ V.boundaryEditor = null;

    function editBoundaries(group) {
        const editor = boundaryState(group);
        const panel = V.mkEl('section', 'organism-boundaries');
        V.boundaryEditor = { panel, group: group.id, token: editor.data.token, update: () => showBoundaryPreview(editor) };
        panel.append(...boundaryHeading(editor));
        const change = boundaryChangeControls(editor);
        editor.form.append(change.kind, change.fields, boundarySubmit(editor, change));
        appendSavedRules(editor);
        panel.append(editor.notice, editor.form, editor.result);
        V.renderInspector();
        V.inspectorBody.scrollTop = 0;
        change.kind.focus();
    }

    const BOUNDARY_CHANGES = [['rename', 'Rename'], ['split', 'Split into a new organ'],
        ['merge', 'Merge into another organ'], ['move', 'Move modules'], ['cell', 'Move cells'],
        ['share', 'Extract shared component']];

    /** What one opening of the boundary editor shares between its form, its preview and its saved rules. */
    function boundaryState(group) {
        const st = V.currentState(), model = st.model, data = model.boundaries;
        const groups = model.anatomy.organGroups, idx = M.indexModel(model);
        const source = groups.find(g => g.id === group.id);
        const form = V.mkEl('div', 'organism-boundary-form');
        const result = V.mkEl('div', 'organism-boundary-result');
        result.setAttribute('aria-live', 'polite');
        const notice = V.mkEl('div', 'organism-error-text');
        notice.setAttribute('role', 'alert');
        return {
            group, model, data, groups, idx, source, form, result, notice,
            assigned: new Set(data.assignedMembers), selected: new Set(), chosenFunctions: new Set(),
            pending: { requested: '', previous: '', waiting: false }
        };
    }

    function boundaryButton(label, key, action) {
        const b = V.mkButton(label, action);
        b.dataset.boundary = key;
        return b;
    }

    function noteLine(text) {
        return V.mkEl('div', 'organism-hit-sub', text);
    }

    function functionLabel(fn) {
        return (fn.qualifiedName || fn.name) + ' · ' + fn.filePath;
    }

    function memberLabel(editor, id) {
        const idx = editor.idx;
        return idx.functionsById.has(id) ? functionLabel(idx.functionsById.get(id)) :
            idx.modulesById.get(id)?.modulePath || id;
    }

    function describeOrgan(g) {
        return [g.id, g.name + ' · ' + g.paths.join(', ')];
    }

    function boundaryChoices(label, key, items) {
        const select = document.createElement('select');
        select.className = 'organism-select';
        select.dataset.boundary = key;
        select.setAttribute('aria-label', label);
        for (const [id, title] of items) select.add(new Option(title, id));
        return select;
    }

    function boundaryHeading(editor) {
        const close = () => {
            V.boundaryEditor = null;
            V.renderInspector();
            V.inspectorBody.scrollTop = 0;
        };
        const back = boundaryButton('← ' + editor.group.name, 'cancel', close);
        const heading = [back, V.mkEl('h4', '', 'Project boundaries'), noteLine(editor.data.document.snapshotId),
            noteLine('Move a whole module or a behavioral cell. Pinned cells keep their own home and source addresses.')];
        if (V.isFolderFiltered) heading.push(noteLine('This preview includes the entire repository.'));
        return heading;
    }

    /** The kind of change and the inputs that kind needs. */
    function boundaryChangeControls(editor) {
        const kind = boundaryChoices('Change', 'kind', BOUNDARY_CHANGES);
        const fields = V.mkEl('div', 'organism-boundary-form');
        const others = editor.groups.filter(g => g.id !== editor.group.id);
        const target = boundaryChoices('Destination organ', 'target', others.map(describeOrgan));
        const name = document.createElement('input');
        name.className = 'organism-select';
        name.maxLength = 100;
        name.dataset.boundary = 'name';
        name.setAttribute('aria-label', 'Organ name');
        const change = { kind, fields, target, name, cellList: boundaryCellList(editor), memberList: boundaryMemberList(editor) };
        kind.addEventListener('change', () => refreshChangeFields(editor, change));
        refreshChangeFields(editor, change);
        return change;
    }

    function refreshChangeFields(editor, { kind, fields, target, name, cellList, memberList }) {
        fields.replaceChildren();
        editor.notice.textContent = '';
        if (['rename', 'split', 'share'].includes(kind.value)) {
            name.value = kind.value === 'rename' ? editor.group.name : '';
            name.placeholder = kind.value === 'share' ? 'Shared component name' : 'Organ name';
            fields.append(name);
        } else fields.append(noteLine('Destination'), target);
        if (kind.value === 'cell') fields.append(noteLine('Choose cells'), cellList);
        else if (['split', 'share', 'move'].includes(kind.value)) fields.append(noteLine('Choose modules'), memberList);
        else {
            const members = [...editor.source.moduleIds, ...(editor.source.functionIds || [])];
            fields.append(noteLine('Members · ' + members.map(id => memberLabel(editor, id)).join(', ')));
        }
    }

    function boundaryCellList(editor) {
        const cellList = V.mkEl('div', 'organism-boundary-form');
        for (const cell of M.atlasAnatomy(editor.model, editor.idx, editor.source).cells) {
            if (cell.functions.length) cellList.append(boundaryCellChoice(editor, cell));
        }
        if (!cellList.childElementCount) cellList.append(noteLine('No function-backed cells in this organ.'));
        return cellList;
    }

    function boundaryCellChoice(editor, cell) {
        const row = V.mkEl('label', 'organism-boundary-member');
        const check = document.createElement('input');
        check.type = 'checkbox';
        check.value = cell.id;
        check.dataset.cell = cell.name;
        check.addEventListener('change', () => {
            for (const fn of cell.functions) {
                if (check.checked) editor.chosenFunctions.add(fn.id);
                else editor.chosenFunctions.delete(fn.id);
            }
        });
        const content = V.mkEl('div');
        content.append(V.mkEl('strong', '', cell.name));
        for (const fn of cell.functions) content.append(noteLine(functionLabel(fn) +
            (editor.assigned.has(fn.id) ? ' · Project-defined' : ' · Follows module')));
        row.append(check, content);
        return row;
    }

    function boundaryMemberList(editor) {
        const memberList = V.mkEl('div', 'organism-boundary-form');
        for (const id of editor.source.moduleIds) memberList.append(boundaryModuleChoice(editor, id));
        return memberList;
    }

    function boundaryModuleChoice(editor, id) {
        const { idx, selected } = editor;
        const row = V.mkEl('label', 'organism-boundary-member');
        const check = document.createElement('input');
        check.type = 'checkbox';
        check.value = id;
        check.addEventListener('change', () => check.checked ? selected.add(id) : selected.delete(id));
        const content = V.mkEl('div');
        const origin = editor.assigned.has(id) ? 'Project-defined · inferred in ' : 'Inferred · ';
        content.append(V.mkEl('strong', '', idx.modulesById.get(id).modulePath),
            noteLine(origin + editor.data.inferredHomes[id]),
            noteLine((idx.filesByModule.get(id) || []).map(f => f.name).join(', ')));
        row.append(check, content);
        return row;
    }

    /** Ask the app what an edit would change; only one question is in flight at a time. */
    function requestBoundaryPreview(editor, label, edit) {
        const pending = editor.pending;
        if (pending.waiting) return;
        pending.requested = label;
        pending.previous = V.currentState().boundaryPreview?.token;
        pending.waiting = true;
        editor.notice.textContent = '';
        editor.form.hidden = true;
        editor.result.replaceChildren(noteLine('Calculating changes…'));
        V.inspectorBody.scrollTop = 0;
        A.post('organismBoundaryPreview', { snapshotId: editor.model.snapshotId, token: editor.data.token, ...edit });
    }

    /**
     * What makes the form incomplete, in the order it is reported.
     * @typedef {{ action: string, name: string, target: string }} BoundaryEntry
     * @type {Array<[string, (editor: any, entry: BoundaryEntry) => boolean]>}
     */
    const BOUNDARY_PROBLEMS = [
        ['Enter a new name.', (editor, { action, name }) => ['rename', 'split', 'share'].includes(action) &&
            (!name || (action === 'rename' && name === editor.source.name))],
        ['Choose another organ as the destination.', (editor, { action, target }) =>
            ['merge', 'move', 'cell'].includes(action) && !target],
        ['Choose at least one cell.', (editor, { action }) => action === 'cell' && !editor.chosenFunctions.size],
        ['Choose at least one module.', (editor, { action }) =>
            ['split', 'share', 'move'].includes(action) && !editor.selected.size],
        ['A split needs at least one module on each side.', (editor, { action }) =>
            action === 'split' && editor.selected.size === editor.source.moduleIds.length]
    ];

    function boundarySubmit(editor, { kind, name, target }) {
        const submit = boundaryButton('Preview changes', 'preview', () => {
            const action = kind.value;
            const entry = { action, name: name.value.trim(), target: target.value };
            const problem = BOUNDARY_PROBLEMS.find(([, applies]) => applies(editor, entry));
            if (problem) {
                editor.notice.textContent = problem[0];
                return;
            }
            requestBoundaryPreview(editor, kind.selectedOptions[0].text, { kind: action === 'cell' ? 'move' : action,
                source: editor.source.id, name: entry.name, target: entry.target,
                members: Array.from(action === 'cell' ? editor.chosenFunctions : editor.selected) });
        });
        submit.classList.add('organism-primary-btn');
        return submit;
    }

    function appendSavedRules(editor) {
        const rules = editor.data.document.rules;
        if (rules.length) editor.form.append(V.mkEl('h4', '', 'Saved rules · ' + rules.length));
        const reviews = id => editor.data.reviews.filter(item => item.ruleId === id);
        for (const rule of rules.slice().sort((a, b) => reviews(b.id).length - reviews(a.id).length)) {
            editor.form.append(savedRuleCard(editor, rule, reviews(rule.id)));
        }
    }

    function savedRuleCard(editor, rule, issues) {
        const card = V.mkEl('div', 'organism-boundary-rule');
        const destination = editor.groups.find(g => g.id === rule.target)?.name || rule.name;
        const kindLabel = rule.kind === 'move' && rule.members.some(id => id.startsWith('fn:')) ? 'cell' : rule.kind;
        const title = BOUNDARY_CHANGES.find(o => o[0] === kindLabel)?.[1] + ' · ' + destination;
        card.append(V.mkEl('strong', '', title), noteLine(rule.kind === 'rename' ? rule.target :
            rule.members.map(id => memberLabel(editor, id)).join(', ')));
        for (const issue of issues) card.append(...replacementRepair(editor, rule, issue));
        card.append(boundaryButton('Remove rule…', 'remove',
            () => requestBoundaryPreview(editor, 'Remove · ' + title, { kind: 'remove', ruleId: rule.id })));
        return card;
    }

    /** What could stand in for a reference a rule has lost, the likely candidates first. */
    function replacementItems(editor, issue) {
        const { model, assigned } = editor;
        const items = issue.isTarget ? editor.groups.map(describeOrgan) : issue.reference.startsWith('fn:') ?
            model.functions.filter(fn => !assigned.has(fn.id)).map(fn => [fn.id, functionLabel(fn)]) :
            model.modules.filter(m => !assigned.has(m.id)).map(m => [m.id, m.modulePath]);
        const score = item => Number(issue.candidates.includes(item[0]));
        items.sort((a, b) => score(b) - score(a));
        return items.map(item => [item[0], (score(item) ? 'Candidate · ' : '') + item[1]]);
    }

    function replacementRepair(editor, rule, issue) {
        const select = boundaryChoices('Replacement for ' + issue.reference, 'replacement',
            [['', 'Choose a replacement…'], ...replacementItems(editor, issue)]);
        const fix = boundaryButton('Preview replacement', 'repair',
            () => requestBoundaryPreview(editor, 'Repair · ' + issue.reference, {
                kind: 'repair', ruleId: rule.id, source: issue.reference, target: select.value
            }));
        fix.disabled = true;
        select.addEventListener('change', () => { fix.disabled = !select.value; });
        const problem = issue.candidates.length > 1 ? 'Ambiguous' : 'Missing';
        return [noteLine(problem + ' · ' + issue.reference), select, fix];
    }

    /** Called when the state changes: show the answer to the pending preview, or why there is none. */
    function showBoundaryPreview(editor) {
        const { pending, form, result } = editor;
        const state = V.currentState(), change = state.boundaryPreview;
        if (state.error) {
            pending.waiting = false;
            form.hidden = false;
            editor.notice.textContent = state.error;
            result.replaceChildren();
            return;
        }
        if (!pending.waiting || !change || change.token === pending.previous) return;
        pending.waiting = false;
        result.replaceChildren(V.mkEl('h4', '', pending.requested));
        const diff = M.boundaryImpact(editor.model, change.groups);
        result.append(boundaryImpactSection('Membership', diff.members));
        result.append(boundaryImpactSection('Connections', diff.connections));
        result.append(noteLine('References needing review · ' + editor.data.reviews.length + ' → ' + change.reviews.length));
        appendPreviewActions(editor, change.token);
    }

    function boundaryImpactSection(title, rows) {
        const box = V.mkSection(title, rows.length, true);
        if (!rows.length) box.body.append(noteLine('No changes'));
        for (const row of rows) {
            const card = V.mkEl('div', 'organism-boundary-rule');
            if (row.title) card.append(V.mkEl('strong', '', row.title));
            card.append(noteLine('Before · ' + row.before), V.mkEl('div', '', 'After · ' + row.after));
            box.body.append(card);
        }
        return box.details;
    }

    function appendPreviewActions({ model, form, result }, token) {
        const apply = boundaryButton('Apply', 'apply', () => {
            apply.disabled = true;
            A.post('organismBoundaryApply', { snapshotId: model.snapshotId, token });
        });
        apply.classList.add('organism-primary-btn');
        result.append(boundaryButton('Edit again', 'again', () => {
            form.hidden = false;
            result.replaceChildren();
        }), apply);
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
