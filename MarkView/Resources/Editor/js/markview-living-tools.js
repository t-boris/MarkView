// @ts-check
/* The Living view's tools: comparison of revisions, work in progress, the security layer, the scenario from one
 * block, the person's own grouping, and the project's declared ways to a model, a database or a cache.
 * markview-living.js calls them through window.MVArchitecture.living.tools;
 * the data comes from Swift (window.setLivingTool, the map's `security`, the Development session). */
(function () {
    const A = window['MVArchitecture'];
    if (!A || !A.ready || !A.living) return;

    const CHANGE = { added: '#2fd6a0', modified: '#ffb020', active: '#ffffff' };
    const STATUS = ['#ff4d6d', '#ffd23f', '#2fd6a0'];
    const STATUS_NAMES = ['No guard near', 'Guard one call away', 'Guarded here'];
    const CONTROL = '#35d6ff';

    let map = null;
    /** The open tool: 'compare', 'security', 'scenario' or none; work in progress shows by itself. */
    let mode = null;
    let revisions = null, comparison = null, scenario = null, failure = '';
    let base = '', target = '', step = 0, playing = null;
    /** Block index to colour, for the open tool or the Development session. */
    let marks = new Map();
    let toolbar = null;

    const element = (tag, parent, cls, text) => {
        const node = document.createElement(tag);
        if (cls) node.className = cls;
        if (text !== undefined) node.textContent = text;
        if (parent) parent.appendChild(node);
        return node;
    };
    const button = (parent, name, run) => {
        const node = element('button', parent, '', name);
        node.type = 'button';
        node.addEventListener('click', run);
        return node;
    };
    const label = index => map.units[map.bricks[index].unit].name + '.' + map.bricks[index].name;
    const hit = (parent, name, detail, run) => {
        const node = element('div', parent, run ? 'living-hit' : 'living-row', name);
        if (detail) element('span', node, '', detail);
        if (run) node.addEventListener('click', run);
        return node;
    };

    // ---- what is lit ----

    /** The blocks a list of changed files touches: by function where the file's functions are known. */
    function changed(details) {
        const result = new Map();
        const byPath = new Map(details.map(detail => [detail.path, detail]));
        map.bricks.forEach((brick, index) => {
            const detail = byPath.get(map.files[brick.file]);
            if (!detail) return;
            const whole = detail.status === 'added' || !detail.functionsSupported;
            const own = whole ? detail : detail.functions.find(f => f.name === brick.name && f.status !== 'removed');
            if (own) result.set(index, detail.active ? CHANGE.active : CHANGE[own.status] || CHANGE.modified);
        });
        return result;
    }

    const session = () => A.ui && A.ui.development && A.ui.development.ready ? A.ui.development : null;

    function light() {
        marks = new Map();
        if (!map) return;
        if (mode === 'compare') {
            if (comparison) marks = changed(comparison.files);
        } else if (mode === 'security') {
            const security = map.security;
            if (!security) return;
            security.controls.forEach(control => control.bricks.forEach(index => marks.set(index, CONTROL)));
            security.boundaries.forEach(boundary => marks.set(boundary.brick, STATUS[boundary.status]));
        } else if (mode === 'scenario') {
            if (!scenario) return;
            scenario.steps.slice(0, step).forEach(taken => marks.set(taken.to, '#ffd23f'));
            marks.set(scenario.start, '#2fd6a0');
            if (step) marks.set(scenario.steps[step - 1].to, '#ffffff');
        } else if (session()) {
            marks = changed(session().files.map(file => file.detail));
        }
    }

    const active = () => mode === 'compare' ? Boolean(comparison)
        : mode === 'scenario' ? Boolean(scenario) : mode === 'security' || Boolean(session());

    function redraw() {
        light();
        A.living.redraw();
    }

    function stop() {
        if (playing) clearInterval(playing);
        playing = null;
    }

    function close() {
        stop();
        mode = null;
        failure = '';
        redraw();
    }

    function openTool(name) {
        if (mode === name) { close(); return; }
        stop();
        mode = name;
        failure = '';
        if (name === 'compare') A.post('livingRevisions', {});
        A.living.select(null);
        redraw();
    }

    // ---- panels ----

    function compareView(panel) {
        element('b', panel, '', 'Compare revisions');
        if (!revisions) { element('span', panel, '', 'Reading the history…'); return; }
        const choose = (title, value, extra, set) => {
            element('h4', panel, '', title);
            const select = element('select', panel, 'living-select');
            extra.concat(revisions).forEach(revision => {
                const option = element('option', select, '', revision.title);
                option.value = revision.id;
            });
            select.value = value;
            select.addEventListener('change', () => set(select.value));
        };
        choose('From', base, [], value => { base = value; });
        choose('To', target, [{ id: '', title: 'Working tree (what is on disk)' }], value => { target = value; });
        button(panel, 'Compare', () => { comparison = null; failure = ''; A.post('livingCompare', { base, target }); });
        button(panel, 'Close', close);
        if (!comparison) return;
        const count = status => comparison.files.filter(file => file.status === status).length;
        element('span', panel, '', count('added') + ' files added, ' + count('modified') + ' changed, ' + count('removed') + ' removed. '
            + 'Lit on the map: ' + marks.size.toLocaleString('en') + ' functions (green added, amber changed).'
            + (comparison.cut ? ' Only the first files are compared.' : ''));
        if (comparison.target) element('span', panel, '', 'The map draws the working tree: what no longer exists there is only listed.');
        comparison.files.forEach(file => {
            const box = element('details', panel);
            element('summary', box, '', file.status + ' · ' + file.path);
            if (!file.functionsSupported) { hit(box, 'Functions of this file are not told apart.'); return; }
            file.functions.forEach(f => {
                const index = map.bricks.findIndex(brick => map.files[brick.file] === file.path && brick.name === f.name);
                hit(box, f.name, f.status, index < 0 || f.status === 'removed' ? null : () => A.living.select(index));
            });
        });
    }

    function securityView(panel) {
        element('b', panel, '', 'Security layer');
        button(panel, 'Close', close);
        const security = map.security;
        if (!security) return;
        element('span', panel, '', 'Read from the words of the code: a guard that is written is found, whether it works is not checked.');
        const boundaries = element('details', panel);
        boundaries.open = true;
        element('summary', boundaries, '', 'Takes input from outside (' + security.boundaries.length + ')');
        security.boundaries.slice(0, 300).forEach(boundary => {
            const guards = boundary.controls.map(i => security.controls[i].title).join(', ');
            const row = hit(boundaries, label(boundary.brick),
                STATUS_NAMES[boundary.status] + ' · ' + boundary.takes + (guards ? ' · ' + guards : ''), () => A.living.select(boundary.brick));
            row.style.borderLeft = '3px solid ' + STATUS[boundary.status];
            row.style.paddingLeft = '6px';
        });
        security.controls.forEach(control => {
            const box = element('details', panel);
            element('summary', box, '', control.title + ' (' + control.bricks.length + ')');
            element('span', box, '', control.threat);
            control.bricks.slice(0, 100).forEach(index => hit(box, label(index), '', () => A.living.select(index)));
        });
    }

    function move(to) {
        step = Math.max(0, Math.min(scenario.steps.length, to));
        if (step === scenario.steps.length) stop();
        redraw();
    }

    function scenarioView(panel) {
        element('b', panel, '', 'Scenario');
        if (!scenario) { element('span', panel, '', 'Following the calls…'); button(panel, 'Close', close); return; }
        element('span', panel, '', 'From ' + label(scenario.start) + '. A path the source allows, not a recording of a run: '
            + 'which branch is taken is left open.');
        button(panel, '◀ Back', () => { stop(); move(step - 1); });
        button(panel, 'Next ▶', () => { stop(); move(step + 1); });
        button(panel, playing ? 'Pause' : 'Play', () => {
            if (playing) { stop(); redraw(); return; }
            if (step === scenario.steps.length) step = 0;
            playing = setInterval(() => move(step + 1), 900);
            move(step + 1);
        });
        button(panel, 'Close', close);
        element('span', panel, '', 'Step ' + step + ' of ' + scenario.steps.length + (scenario.cut ? ' (the path goes further)' : ''));
        if (!scenario.steps.length) hit(panel, 'It calls no function of this program.');
        scenario.steps.forEach((taken, i) => {
            const row = hit(panel, (i + 1) + '. ' + label(taken.to),
                (taken.line ? 'from ' + label(taken.from) + ', line ' + taken.line : 'handed over by ' + label(taken.from))
                + (taken.condition ? ' · only ' + taken.condition : ''), () => { stop(); move(i + 1); });
            row.style.marginLeft = (taken.depth - 1) * 10 + 'px';
            if (i + 1 === step) {
                row.classList.add('living-now');
                A.living.form.message(element('div', panel, 'living-message-card'), taken);
                setTimeout(() => row.scrollIntoView({ block: 'nearest' }), 0);
            }
        });
    }

    /** Follows the calls from one block, on the picture and in the panel. */
    function play(index) {
        stop();
        mode = 'scenario';
        scenario = null;
        step = 0;
        failure = '';
        A.post('livingScenario', { brick: index });
        A.living.select(null);
        redraw();
    }

    /** What a scenario can start from: a request the program answers, or a screen a person uses. */
    function entrances(container) {
        const calling = new Set(map.wires.map(wire => wire.from));
        const routed = new Set(((map.security && map.security.boundaries) || [])
            .filter(boundary => boundary.takes.startsWith('receives HTTP')).map(boundary => boundary.brick));
        const found = [];
        map.bricks.forEach((brick, index) => {
            if (!calling.has(index)) return;
            if (routed.has(index)) found.push({ index, name: label(index) + ' · ' + map.files[brick.file], first: 0 });
            else if (brick.kind === 0) found.push({ index, name: label(index), first: 1 });
        });
        if (!found.length) return;
        element('h4', container, '', 'Simulate a scenario');
        const select = element('select', container, 'living-select');
        element('option', select, '', 'Choose where it starts…').value = '';
        found.sort((a, b) => a.first - b.first || a.name.localeCompare(b.name)).forEach(item => {
            element('option', select, '', item.name).value = String(item.index);
        });
        select.addEventListener('change', () => { if (select.value !== '') play(Number(select.value)); });
    }

    /** Takes the panel while a tool is open and nothing is selected. */
    function panel(container) {
        if (failure) element('p', container, 'living-doc', failure);
        if (mode === 'compare') compareView(container);
        else if (mode === 'security') securityView(container);
        else if (mode === 'scenario') scenarioView(container);
        else return false;
        return true;
    }

    // ---- the person's grouping ----

    const regroup = rule => A.post('livingRegroup', rule);

    function form(container, title, value, choices, save) {
        element('h4', container, '', title);
        const line = element('form', container, 'living-group');
        const input = element('input', line);
        input.value = value;
        if (choices) {
            const list = element('datalist', line);
            list.id = 'living-groups';
            choices.forEach(choice => { element('option', list).value = choice; });
            input.setAttribute('list', list.id);
        }
        element('button', line, '', 'Save').type = 'submit';
        line.addEventListener('submit', event => { event.preventDefault(); if (input.value.trim() !== value) save(input.value.trim()); });
    }

    function moving(container, index) {
        const unit = map.units[index];
        const places = [];
        map.systems.forEach(system => system.modules.forEach(module => places.push(system.name + ' / ' + module)));
        const system = map.systems[unit.system];
        form(container, 'Move to system / module (kept for this project)', system.name + ' / ' + system.modules[unit.module], places, value => {
            const [to, module] = value.split(' / ').map(part => part.trim());
            if (to && module) regroup({ kind: 'move', file: map.files[unit.file], unit: unit.name, system: to, module });
        });
    }

    /** The grouping controls of a system, a module or a class, by its path from the whole program. */
    function group(container, path) {
        if (!map) return;
        stop();
        if (path.length === 1) {
            const name = map.systems[path[0]].name;
            form(container, 'Name of this system', name, null, value => regroup({ kind: 'renameSystem', system: name, name: value }));
        } else if (path.length === 2) {
            const system = map.systems[path[0]], module = system.modules[path[1]];
            form(container, 'Name of this module', module, null,
                value => regroup({ kind: 'renameModule', system: system.name, module, name: value }));
        } else if (path.length === 3) {
            const unit = map.units[path[2]];
            if (unit.isClass) contact(element('div', container), unit.name, map.files[unit.file]);
            moving(container, path[2]);
        } else {
            return;
        }
        if (map.staleRules) element('span', container, '', map.staleRules + ' saved changes no longer match the code.');
        button(container, 'Forget my grouping', () => regroup({ kind: 'reset' }));
    }

    /** The actions of a selected block. A selection stops a playing scenario. */
    function brick(container, index) {
        stop();
        button(container, 'Scenario from here', () => play(index));
        const unit = map.units[map.bricks[index].unit];
        // A function of a class is used through its class; a free function is named itself.
        if (!unit.isClass) contact(element('div', container), map.bricks[index].name, map.files[map.bricks[index].file]);
        group(element('div', container), [unit.system, unit.module, map.bricks[index].unit]);
    }

    // ---- the project's own ways to a model, a database or a cache ----

    /** What a declaration may reach: its key in the file, its words, and its number among the page's lists of stores. */
    const REACHES = [['ai', 'AI', 3], ['database', 'a database', 0], ['cache', 'a cache', 1]];
    const reached = key => (REACHES.find(item => item[0] === key) || ['', key])[1];
    /** A change of the declarations that waits for its answer, and why the last one was refused. */
    let declaring = false, refusal = '';

    function changeContact(change) {
        declaring = true;
        refusal = '';
        A.post('livingContact', change);
    }

    const forget = point => changeContact({ kind: 'remove', name: point.entry.name, file: point.entry.file });

    /** What the project says about a class or a free function: the way it is declared to be, or the three it may be. */
    function contact(container, name, file) {
        const point = (map.contactPoints || []).find(item => !item.problem && item.entry.name === name && item.file === file);
        // Rarely needed, so folded; open while it has something to say.
        const box = element('details', container);
        box.open = Boolean(point || refusal);
        element('summary', box, '', 'How the project reaches AI, a database or a cache');
        if (point) {
            element('span', box, '', name + ' is declared as the project\'s way to ' + reached(point.entry.reaches) + ': ' +
                point.blocks.toLocaleString('en') + ' blocks are marked by it.');
            button(box, 'Remove the declaration', () => forget(point));
        } else {
            element('span', box, '', 'When the project reaches one of them through ' + name +
                ', say so: the blocks that use it directly are marked. Kept in xray-contact-points.json, with the code.');
            REACHES.forEach(([reaches, title]) => {
                button(box, 'It reaches ' + title, () => changeContact({ kind: 'declare', name, file, reaches }));
            });
        }
        if (refusal) element('p', box, 'living-doc', refusal);
    }

    /** The project's declarations for one of the page's stores, the ones the code no longer holds among them. */
    const declaredFor = store => (map && map.contactPoints || [])
        .filter(point => (REACHES.find(item => item[0] === point.entry.reaches) || [])[2] === store);

    /** The declarations at the head of a store's list: what each marks and where it is declared, or why it marks nothing. */
    function declared(box, store) {
        declaredFor(store).forEach(point => {
            const where = point.problem || point.blocks.toLocaleString('en') + ' blocks · ' + point.file + ':' + point.line +
                (point.entry.note ? ' · ' + point.entry.note : '');
            const node = hit(box, point.entry.name + ' · declared by the project', where,
                point.problem ? null : () => A.post('openFile', { path: point.file, line: point.line }));
            if (point.problem) node.classList.add('living-stale');
            button(node, 'Remove', event => { event.stopPropagation(); forget(point); });
        });
    }

    /** What went wrong with the declarations: a file that was not read, a change that was refused. */
    function declaredNotice(container) {
        if (map && map.contactProblem) {
            element('p', container, 'living-doc living-stale', 'xray-contact-points.json was not read, so nothing it declares is marked: ' + map.contactProblem);
        }
        if (refusal) element('p', container, 'living-doc', refusal);
    }

    function chrome(dom) {
        if (!toolbar) {
            toolbar = element('nav', dom.channels.parentElement, 'living-tools');
            dom.channels.parentElement.insertBefore(toolbar, dom.channels);
            element('span', toolbar, '', 'Tools');
            [['compare', 'Compare revisions'], ['security', 'Security / Protection']].forEach(([name, title]) => {
                button(toolbar, title, () => openTool(name)).dataset.tool = name;
            });
        }
        toolbar.querySelectorAll('button').forEach(node => node.classList.toggle('on', node.dataset.tool === mode));
    }

    /** A new map: what pointed into the old one by number is dropped. */
    function mapped(next) {
        map = next;
        declaring = false;
        stop();
        scenario = null;
        if (mode === 'scenario') mode = null;
        light();
    }

    window['setLivingTool'] = function (root, payload) {
        if (!map || root !== A.living.root()) return;
        if (payload.error && declaring) {
            refusal = payload.error;
            declaring = false;
        } else if (payload.error) {
            failure = payload.error;
        }
        if (payload.revisions) {
            revisions = payload.revisions;
            const commits = revisions.filter(revision => !revision.title.startsWith('branch '));
            if (!revisions.some(revision => revision.id === base)) base = commits.length ? commits[0].id : '';
            if (!revisions.some(revision => revision.id === target)) target = '';
        }
        if (payload.compare) comparison = payload.compare;
        if (payload.source) { A.living.gotSource(payload.source); return; }
        if (payload.scenario) { scenario = payload.scenario; step = Math.min(1, scenario.steps.length); }
        redraw();
    };

    A.living.tools = {
        active, panel, group, brick, chrome, mapped, entrances, declared, declaredFor, declaredNotice,
        staleDeclared: store => declaredFor(store).some(point => point.problem),
        security: () => mode === 'security',
        scenario: () => mode === 'scenario' && scenario ? { start: scenario.start, steps: scenario.steps, step } : null,
        markOf: index => active() ? marks.get(index) || null : undefined,
        developmentChanged: () => { if (map) redraw(); },
    };
})();
