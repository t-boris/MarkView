/* Living map: every function is one block. Blocks are put together into systems, and the reader dives
 * organism > system > module > class > function. Data: LivingMap (Core), sent by window.setLivingMap. */
(function () {
    'use strict';
    const A = window['MVArchitecture'] || (window['MVArchitecture'] = {});
    const KINDS = ['screens & input', 'talks to the web page', 'logic', 'data', 'outside world', 'asks AI', 'no link found yet'];
    const MODES = ['Living form', 'Deployment', 'Applications'];
    const FORM = 0, BOARD = 1, APPS = 2;
    const flat = () => mode === APPS || mode === BOARD;
    // Systems run through the whole body: a filter lights their blocks where they already are.
    const SYSTEMS = [['Sensory', '#ffab4a', 'screens, menus, keys, what a person does'],
        ['Transport', '#ffe066', 'carries data between parts: bridge, sockets, queues, events'],
        ['Accumulating', '#3ee08f', 'files, databases, settings, caches'],
        ['Protective', '#ff5d73', 'keeps the bad out: checks, permissions, keys, limits, locks'],
        ['Consciousness', '#35d6ff', 'decisions, choosing the next step, asking AI'],
        ['Integration', '#e27dff', 'network, other services, other programs'],
        ['Immune', '#f4f7ff', 'deals with what broke: errors, retries, timeouts, recovery, watchdogs'],
        ['Nervous', '#ff8fd0', 'tells about changes: notifications, observers, subscriptions, callbacks'],
        ['Memory', '#b7a6ff', 'changes the state the program holds'],
        ['Rhythm', '#c6ff5e', 'runs by itself: timers, schedules, polling, delays'],
        ['Muscle', '#ff7a3d', 'heavy and parallel work: background tasks, threads, workers'],
        ['Digestive', '#d9b36c', 'takes input apart: parsing, decoding, tokenizing, indexing'],
        ['Excretory', '#8a9a6b', 'removes what is no longer needed: cleanup, closing, stopping, migrations'],
        ['Reproductive', '#ffb3a0', 'builds, installs, updates, deploys, generates'],
        ['Self-observation', '#5ee6d0', 'says what happens inside: logs, metrics, traces'],
        ['Skeleton', '#d5dbe6', 'holds the program together: entry points, registries, composition'],
        ['Tested', '#4f9dff', 'called directly by a test; what stays dim has no direct test']];
    const MOVES = ' Drag to move, scroll to zoom, right-drag or Shift-drag to rotate.';
    const HINTS = [
        'What comes in is on the left, what the program keeps and calls on the right, shared parts below. Click a part, a line, IN or OUT; double-click to dive in.' + MOVES,
        'One row per way of shipping: what, built by what, into what, where it goes. Drag to move, scroll to zoom. Click a card for details, its file:line to open it.',
        'What the repository is made of and how its programs reach each other. Drag to move, scroll to zoom. Click a box; its card leads down to the code.',
    ];
    /** A block is as big as its code is long; its form says how many decisions it takes. */
    const FORMS = [['simple', 2], ['branching', 9], ['tangled', Infinity]];
    const formOf = brick => FORMS.findIndex(form => brick.branches <= form[1]);
    const sizeOf = brick => Math.min(2.6, 0.34 * Math.cbrt((brick.end - brick.line + 1)) + 0.14);
    // What one block reaches another by. The first six are carriers a block's own code speaks.
    const CHANNELS = [['Web bridge', '#ffe066'], ['HTTP', '#4f9dff'], ['gRPC', '#e27dff'], ['Message bus', '#ff7a3d'],
        ['Storage', '#3ee08f'], ['IPC and queues', '#35d6ff'], ['Calls', '#cfdcf5'], ['Callbacks', '#ff8fd0'],
        ['Events', '#c6ff5e'], ['Hooks', '#ff9a3a']];
    /** Every kind of communication has a colour and a mark of its own, on the picture and on its chip. */
    const MARKS = ['◯', '▲', '◭', '■', '⬢', '◆', '·', '●', '✦', '∞'];
    const STORES = [['Databases', '#2fd6a0'], ['Cache', '#ffd23f'], ['Security', '#ff4d6d'], ['AI: models and MCP', '#35d6ff']];
    /** Calls and callbacks are one side calling the other; every other channel is something said between parts. */
    const calling = channel => channel === 6 || channel === 7;

    let root = null, map = null, mode = 0, focus = [], lit = 0, found = null, asking = '', picked = null, over = null, view = null, stage = null, loading = false, visible = false, three = null;
    let dom = null;
    let failed = false;
    /** The person cleared the search: an answer still on its way is not shown. */
    let cleared = false;
    /** The picture has to be drawn again, and its labels placed again. */
    let stale = true, lastDrawn = 0;
    const boxes = new WeakMap();
    /** The deployment board: where it was dragged to, and the data it was drawn from. */
    const sheet = { x: 0, y: 0, scale: 1 };
    let drawn = '';
    const explained = new Map();
    /** The code of the blocks that were looked at, by block number. */
    const sources = new Map();
    /** What the filters have switched off. Everything is on until the person says otherwise. */
    const off = { channels: new Set(), ends: new Set(), systems: new Set(), parts: new Set() };
    let sieveOpen = false;
    let wanting = null;
    let wanted = '';

    const element = (tag, parent, cls, text) => {
        const node = document.createElement(tag);
        if (cls) node.className = cls;
        if (text !== undefined) node.textContent = text;
        if (parent) parent.appendChild(node);
        return node;
    };

    function loadThree() {
        if (window['MVThree']) return Promise.resolve(window['MVThree']);
        if (!three) {
            three = new Promise((resolve, reject) => {
                const script = element('script', document.head);
                script.onload = () => resolve(window['MVThree']);
                script.onerror = () => { three = null; reject(new Error('The 3D library did not load.')); };
                script.src = 'vendor/js/three.bundle.js';
            });
        }
        return three;
    }

    function mount() {
        const host = document.getElementById('arch-living');
        if (!host) return null;
        if (dom) return dom;
        const canvas = element('div', host, 'living-canvas');
        const labels = element('div', host, 'living-labels');
        const board = element('div', host, 'living-board');
        const paper = element('div', board, 'living-sheet');
        movable(board);
        const io = element('aside', host, 'living-io');
        const ioHead = element('button', io, 'living-io-title', 'System IN / OUT');
        ioHead.type = 'button';
        ioHead.addEventListener('click', () => { A.living.panels.toggle('left'); renderCard(); });
        const ioBody = element('div', io);
        const head = element('header', host, 'living-head');
        const crumbs = element('nav', head, 'living-crumbs');
        const hint = element('p', head);
        const modes = element('nav', host, 'living-modes');
        MODES.forEach((name, index) => {
            element('button', modes, '', name).addEventListener('click', () => { mode = index; picked = null; rebuild(true); });
        });
        const search = element('form', host, 'living-search');
        const input = element('input', search);
        input.type = 'search';
        input.placeholder = 'A word, or a question…';
        element('button', search, '', 'Find').type = 'submit';
        const ask = element('button', search, '', 'Ask AI');
        ask.type = 'button';
        const send = action => {
            const query = input.value.trim();
            if (!query) return;
            asking = action === 'livingAsk' ? 'The assistant is choosing words to look for…' : 'Searching…';
            cleared = false;
            renderChrome();
            A.post(action, { query });
        };
        search.addEventListener('submit', event => { event.preventDefault(); send('livingSearch'); });
        ask.addEventListener('click', () => send('livingAsk'));
        input.addEventListener('search', () => { if (!input.value) forget(); });
        const bottom = element('div', host, 'living-bottom');
        const channels = element('nav', bottom, 'living-channels');
        const sieve = element('div', host, 'living-sieve');
        sieve.hidden = true;
        const toggle = element('button', channels, 'living-sift', 'Filters');
        toggle.type = 'button';
        toggle.addEventListener('click', () => { sieveOpen = !sieveOpen; renderChrome(); });
        const legend = element('div', bottom, 'living-legend');
        dom = { host, canvas, labels, io, ioBody, board, sheet: paper, crumbs, hint, modes, sieve, toggle, channels, input, legend, tip: element('div', host, 'living-tip'),
                panel: element('aside', host, 'living-panel'), message: element('div', host, 'living-message') };
        A.living.panels.mount(dom);
        return dom;
    }

    function say(text) {
        if (!dom) return;
        dom.message.textContent = text || '';
        dom.message.hidden = !text;
    }

    // ---- what is on screen: the bodies of the current level, their blocks and the calls between them ----

    /** The body a unit belongs to at the current depth, or -1 when the unit is outside the opened body. */
    function bodyOfUnit(unit) {
        if (focus.length > 0 && unit.system !== focus[0]) return -1;
        if (focus.length > 1 && unit.module !== focus[1]) return -1;
        if (focus.length > 2) return -1;
        return focus.length === 0 ? unit.system : focus.length === 1 ? unit.module : -2;
    }

    function compose() {
        const bodies = new Map();
        const owner = new Array(map.bricks.length).fill(null);
        const body = (key, name, detail) => {
            let found = bodies.get(key);
            if (!found) { found = { key, name, detail, bricks: [] }; bodies.set(key, found); }
            return found;
        };
        const services = mode === FORM && !focus.length && A.living.form ? A.living.form.shared() : new Map();
        map.bricks.forEach((brick, index) => {
            const unit = map.units[brick.unit];
            let target = null;
            if (focus.length === 3) {
                if (brick.unit === focus[2]) target = body(index, brick.name, map.files[brick.file] + ':' + brick.line);
            } else if (focus.length === 2) {
                if (bodyOfUnit({ system: unit.system, module: unit.module }) === -2) target = body(brick.unit, unit.name, unit.isClass ? 'class' : 'free functions');
            } else if (services.has(brick.unit)) {
                target = body(-brick.unit - 1, A.living.form.serviceName(brick.unit), '');
                target.service = true;
            } else {
                const key = bodyOfUnit(unit);
                if (key >= 0) target = body(key, focus.length ? map.systems[focus[0]].modules[key] : map.systems[key].name, '');
            }
            if (target) { target.bricks.push(index); owner[index] = target; }
        });
        const list = Array.from(bodies.values()).sort((a, b) => b.bricks.length - a.bricks.length || a.key - b.key);
        list.forEach((item, index) => { item.index = index; });

        const links = new Map();
        const add = (a, b, count) => {
            if (a === undefined || b === undefined || a === b) return;
            const key = a < b ? a + ':' + b : b + ':' + a;
            links.set(key, (links.get(key) || 0) + count);
        };
        if (focus.length === 3) {
            map.calls.forEach(call => add(owner[call.from] && owner[call.from].index, owner[call.to] && owner[call.to].index, call.count));
        } else {
            const unitBody = new Map();
            owner.forEach((item, index) => { if (item) unitBody.set(map.bricks[index].unit, item.index); });
            map.links.forEach(link => add(unitBody.get(link.from), unitBody.get(link.to), link.count));
        }
        return {
            bodies: list, owner,
            links: Array.from(links, ([key, count]) => { const [a, b] = key.split(':').map(Number); return { a, b, count }; })
                .sort((x, y) => y.count - x.count)
        };
    }

    // ---- the scene ----

    function createStage(T) {
        const renderer = new T.WebGLRenderer({ antialias: true });
        renderer.setPixelRatio(Math.min(window.devicePixelRatio, 1.5));
        dom.canvas.appendChild(renderer.domElement);
        const scene = new T.Scene();
        scene.background = new T.Color('#0a0d13');
        const camera = new T.PerspectiveCamera(36, 1, 1, 20000);
        scene.add(new T.HemisphereLight('#ffffff', '#252c3d', 2.1));
        const sun = new T.DirectionalLight('#ffffff', 1.3);
        sun.position.set(80, 160, 100);
        scene.add(sun);
        const controls = new T.OrbitControls(camera, renderer.domElement);
        controls.enableDamping = true;
        // A plain drag moves the picture; the right button, or Shift with a drag, turns it.
        controls.mouseButtons = { LEFT: T.MOUSE.PAN, MIDDLE: T.MOUSE.DOLLY, RIGHT: T.MOUSE.ROTATE };
        controls.zoomToCursor = true;
        const made = { T, renderer, scene, camera, controls, group: null, ray: new T.Raycaster(), mouse: new T.Vector2(), size: [0, 0] };
        const canvas = renderer.domElement;
        let pressed = null;
        // Labels let the mouse through, so a drag or the wheel works over them too; a click is matched to them here.
        canvas.addEventListener('pointerdown', e => {
            pressed = e.button === 0 ? [e.clientX, e.clientY] : null;
            canvas.style.cursor = 'grabbing';
        });
        canvas.addEventListener('pointerup', e => {
            canvas.style.cursor = '';
            if (pressed && Math.hypot(e.clientX - pressed[0], e.clientY - pressed[1]) < 5) {
                const label = labelAt(e);
                if (label) label.click(); else if (formShown()) pickOn(under(e));
            }
            pressed = null;
        });
        canvas.addEventListener('pointermove', e => { if (!pressed) hover(e); });
        canvas.addEventListener('pointerleave', () => hover(null));
        canvas.addEventListener('dblclick', e => {
            const label = labelAt(e);
            if (label) label.dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
            else if (formShown()) { const hit = under(e); if (hit && (hit.brick !== undefined || hit.body !== undefined)) open(hit.brick ?? hit.body); }
        });
        return made;
    }

    /** The label under the pointer that does something when clicked. */
    function labelAt(event) {
        const found = view && view.labels.find(({ node }) => {
            if (!node.classList.contains('living-action') || node.style.display === 'none') return false;
            const box = node.getBoundingClientRect();
            return event.clientX >= box.left && event.clientX <= box.right && event.clientY >= box.top && event.clientY <= box.bottom;
        });
        return found ? found.node : null;
    }

    function select(brick) {
        choosePart(brick === null || brick === undefined ? null : { brick });
    }

    /** The one way a choice is made: the panel and the picture follow it. */
    function choosePart(choice) {
        picked = choice;
        over = null;
        renderChrome();
        if (view) { drawBlocks(); paint(); }
        renderCard();
    }

    const formShown = () => mode === FORM && Boolean(view);

    function under(event) {
        const box = stage.renderer.domElement.getBoundingClientRect();
        stage.mouse.set((event.clientX - box.left) / box.width * 2 - 1, -(event.clientY - box.top) / box.height * 2 + 1);
        stage.ray.setFromCamera(stage.mouse, stage.camera);
        return A.living.form.under(stage.ray, stage.camera, { x: event.clientX - box.left, y: event.clientY - box.top, width: box.width, height: box.height });
    }

    function pickOn(hit) {
        if (!hit) choosePart(null);
        else if (hit.message) choosePart({ message: hit.message });
        else if (hit.edge) choosePart({ edge: hit.edge });
        else if (hit.end) choosePart({ end: hit.end, from: hit.from });
        else choosePart(hit);
    }

    function open(brick) {
        if (brick === null || brick === undefined) return;
        const item = view.owner[brick];
        if (focus.length === 3) {
            const found = map.bricks[brick];
            A.post('openFile', { path: map.files[found.file], line: found.line, endLine: found.end });
            return;
        }
        focus = pathOf(item);
        picked = null;
        over = null;
        // A system with a single module, or a module with a single class, shows nothing new: go one step deeper.
        const next = compose();
        if (next.bodies.length === 1 && focus.length < 3) focus = focus.concat(next.bodies[0].key);
        rebuild(true);
    }

    /** Where a body of the picture is in the program: its system, module and class. */
    function pathOf(body) {
        if (!body.service) return focus.concat(body.key);
        const number = -body.key - 1, unit = map.units[number];
        return [unit.system, unit.module, number];
    }

    /** A block the filters leave on the picture: its part is on, and one of its systems when some are off. */
    function kept(index) {
        const brick = map.bricks[index];
        if (off.parts.has(map.systems[map.units[brick.unit].system].name)) return false;
        return !off.systems.size || SYSTEMS.some(([name], i) => !off.systems.has(name) && brick.systems >> i & 1);
    }

    const channelOn = channel => !off.channels.has(CHANNELS[channel][0]);

    /** With a few systems left on, each gets its colour and its circulation. */
    function chosenSystems() {
        const on = SYSTEMS.map(([name], i) => off.systems.has(name) ? 0 : 1 << i).filter(Boolean);
        return off.systems.size && on.length <= 4 ? on.reduce((bits, bit) => bits | bit, 0) : 0;
    }

    /** The first chosen system a block serves, or -1. */
    function systemOf(brick) {
        const shared = brick.systems & lit;
        return shared ? SYSTEMS.findIndex((system, i) => shared & (1 << i)) : -1;
    }

    /** A function that names it, one that has it in its file or its lines, and one that only calls such a function. */
    const MATCHED = ['#ffffff', '#ffd23f', '#8a5a30'];

    // ---- relevance: how much of each component is about what was searched ----

    /** The name the assistant's rating of a body goes by, or null for one it is not asked about. */
    const ratedKey = body => body.service || focus.length > 1 ? null : focus.length ? 's' + focus[0] + 'm' + body.key : 's' + body.key;

    /** `value` is what is shown: the assistant's rating where it gave one, else the share the code shows. */
    function relevance(body) {
        if (!found) return null;
        let known = found.measured.get(body);
        if (known) return known;
        let mass = 0, matched = 0, connected = 0;
        body.bricks.forEach(index => {
            const hit = found.hits.get(index);
            if (!hit) return;
            if (hit.weight) { mass += hit.weight; matched += 1; } else connected += 1;
        });
        const share = mass / body.bricks.length, key = ratedKey(body);
        const rated = found.ratings && key !== null ? found.ratings[key] : undefined;
        known = { mass, matched, connected, total: body.bricks.length, share, rated, value: rated ? rated.relevance / 100 : share,
                  ofAll: found.mass ? mass / found.mass : 0 };
        found.measured.set(body, known);
        return known;
    }

    /** The bodies on the picture, the most relevant first. The assistant's ratings and the shares of the code are
     *  two measures, so the rated bodies come first and the rest follow them. */
    const ranked = () => view.bodies.map(body => Object.assign({ body }, relevance(body)))
        .sort((a, b) => Number(Boolean(b.rated)) - Number(Boolean(a.rated)) || b.value - a.value || b.mass - a.mass || b.connected - a.connected);

    /** 0 for a body that is not about it, up to 1 for the one that is most, in proportion: the picture shows the
     *  difference between them. A body the assistant was not asked about is never drawn stronger than the weakest
     *  one it rated. */
    function strength(body) {
        const about = relevance(body);
        if (!about.value) return 0;
        const { floor, top } = scale();
        return Math.min(about.rated ? about.value : Math.min(about.value, floor), top) / top;
    }

    /** The bodies named on the picture during a search: the few strongest, and any at least a fifth as strong as the
     *  strongest. The panel lists them all. */
    function named(body) {
        const known = scale();
        known.first = known.first || new Set(ranked().filter(item => item.value).slice(0, 6).map(item => item.body));
        return known.first.has(body) || strength(body) >= 0.2;
    }

    /** The strongest of the bodies on the picture, and the weakest the assistant rated: worked out once per picture. */
    function scale() {
        let known = found.measured.get(view);
        if (known) return known;
        const all = view.bodies.map(relevance), rated = all.filter(other => other.rated && other.value).map(other => other.value);
        known = { floor: rated.length ? Math.min(...rated) : 1, top: Math.max(...(rated.length ? rated : all.map(other => other.value))) };
        found.measured.set(view, known);
        return known;
    }

    const percent = value => value > 0 && value < 0.01 ? '<1%' : Math.round(value * 100) + '%';
    const badge = about => about.value ? (about.rated ? 'AI ' : '') + percent(about.value) : about.connected ? 'calls only' : '0%';

    /** The colour a block is lit with by the search or the chosen systems, or null. */
    function markOf(index) {
        const tool = A.living.tools && A.living.tools.markOf(index);
        if (tool !== undefined) return tool;
        if (found) { const hit = found.hits.get(index); return hit ? MATCHED[hit.weight >= 1 ? 0 : hit.weight ? 1 : 2] : null; }
        const system = lit ? systemOf(map.bricks[index]) : -1;
        return system >= 0 ? SYSTEMS[system][1] : null;
    }

    const matched = index => Boolean(found.hits.get(index)?.weight);
    const marking = () => Boolean(found || lit || (A.living.tools && A.living.tools.active()));

    /** The blocks at the size the filters, the search and the chosen systems leave them, and the form's lines. */
    function drawBlocks() {
        place(new stage.T.Matrix4(), index => {
            if (!kept(index)) return 0;
            const hit = found && found.hits.get(index);
            if (hit) return hit.weight ? 0.7 + 0.5 * hit.weight : 0.45;
            return marking() && !markOf(index) ? 0.3 : 1;
        });
        A.living.form.draw();
    }

    /** Every block at its place, scaled by its length and by `factor`. */
    function place(matrix, factor) {
        view.meshes.forEach(mesh => {
            mesh.userData.shown.forEach((index, i) => {
                const at = view.position.get(index), size = sizeOf(map.bricks[index]) * view.scale * factor(index);
                mesh.setMatrixAt(i, matrix.makeScale(size, size, size).setPosition(at.x, at.y, at.z));
            });
            mesh.instanceMatrix.needsUpdate = true;
        });
    }

    /** A block has the colour of its body; a chosen block and what it calls stand out. */
    function paint() {
        const color = new stage.T.Color();
        const chosen = picked && picked.brick !== undefined ? picked.brick : null;
        const near = new Set();
        if (chosen !== null) map.wires.forEach(wire => {
            if (wire.from === chosen) near.add(wire.to);
            if (wire.to === chosen) near.add(wire.from);
        });
        view.meshes.forEach(mesh => mesh.userData.shown.forEach((index, i) => {
            const body = view.owner[index], mark = markOf(index);
            const part = body.parts.findIndex(item => item.bricks.includes(index));
            color.set(mark || A.living.form.bodyColor(body));
            if (!mark) color.offsetHSL(0, 0, ((part % 5) - 2) * 0.06);
            if (marking() && !mark) color.multiplyScalar(0.12);
            if (chosen !== null) {
                if (index === chosen) color.set('#ffffff');
                else if (near.has(index)) color.set('#ffd76a');
                else color.multiplyScalar(0.4);
            }
            mesh.setColorAt(i, color);
        }));
        view.meshes.forEach(mesh => { if (mesh.instanceColor) mesh.instanceColor.needsUpdate = true; });
    }

    /** On the form, pointing at a body shows its connections until something is chosen. */
    function hoverForm(event) {
        const hit = event ? under(event) : null;
        stage.renderer.domElement.style.cursor = hit || (event && labelAt(event)) ? 'pointer' : '';
        dom.tip.style.display = 'none';
        if (hit && hit.brick !== undefined) {
            const host = dom.host.getBoundingClientRect();
            dom.tip.textContent = '';
            element('b', dom.tip, '', map.units[map.bricks[hit.brick].unit].name + '.' + map.bricks[hit.brick].name);
            element('span', dom.tip, '', map.files[map.bricks[hit.brick].file] + ':' + map.bricks[hit.brick].line);
            dom.tip.style.display = 'block';
            dom.tip.style.left = Math.min(event.clientX - host.left + 14, host.width - 380) + 'px';
            dom.tip.style.top = Math.min(event.clientY - host.top + 14, host.height - 140) + 'px';
        }
        if (hit && (hit.edge || hit.message || (hit.end && hit.from !== null))) {
            const host = dom.host.getBoundingClientRect(), about = A.living.form.describe(hit);
            dom.tip.textContent = '';
            element('b', dom.tip, '', about.title);
            about.lines.forEach(line => element('span', dom.tip, '', line));
            element('span', dom.tip, 'living-go', 'click to read it');
            dom.tip.style.display = 'block';
            dom.tip.style.left = Math.min(event.clientX - host.left + 14, host.width - 380) + 'px';
            dom.tip.style.top = Math.min(event.clientY - host.top + 14, host.height - 180) + 'px';
        }
        // On a line the picture stays as it is: letting go of the part that showed it would take the line away.
        if (hit && (hit.edge || hit.message || hit.end)) return;
        const next = !picked && hit && hit.body !== undefined && view.owner[hit.body] ? view.owner[hit.body].index : null;
        if (next !== over) { over = next; A.living.form.draw(); }
    }

    function hover(event) {
        if (!formShown()) return;
        if (!event) A.living.form.light();
        hoverForm(event);
    }

    function clearScene() {
        if (!stage || !stage.group) return;
        stage.group.traverse(node => {
            if (node.geometry) node.geometry.dispose();
            if (node.material) node.material.dispose();
        });
        stage.scene.remove(stage.group);
        stage.group = null;
    }

    function forget() {
        found = null;
        asking = '';
        cleared = true;
        rebuild(false);
    }

    function rebuild(moveCamera) {
        renderChrome();
        if (flat()) { if (dom) board(moveCamera); return; }
        drawn = '';
        if (!map || !stage) return;
        const T = stage.T;
        clearScene();
        const group = stage.group = new T.Group();
        stage.scene.add(group);
        dom.labels.textContent = '';
        dom.tip.style.display = 'none';
        const next = compose();
        if (!next.bodies.length) { view = null; say('No functions were found here.'); return; }
        say('');
        const shown = [];
        next.bodies.forEach(body => shown.push(...body.bricks));
        const room = freeRoom();
        const position = A.living.form.build(T, group, next.bodies, next.owner, room.aspect).position;

        // A cube, a diamond and a spiked star, each about one unit wide.
        const star = () => {
            const shape = new T.IcosahedronGeometry(0.45, 0);
            const points = shape.getAttribute('position'), out = [];
            for (let face = 0; face < points.count; face += 3) {
                const corners = [0, 1, 2].map(n => new T.Vector3().fromBufferAttribute(points, face + n));
                const tip = corners[0].clone().add(corners[1]).add(corners[2]).normalize().multiplyScalar(1.05);
                for (let edge = 0; edge < 3; edge++) out.push(corners[edge], corners[(edge + 1) % 3], tip);
            }
            const geometry = new T.BufferGeometry().setFromPoints(out);
            geometry.computeVertexNormals();
            return geometry;
        };
        const forms = [new T.BoxGeometry(0.85, 0.85, 0.85), new T.OctahedronGeometry(0.75), star()];
        const meshes = forms.map((geometry, form) => {
            const own = shown.filter(index => formOf(map.bricks[index]) === form);
            const mesh = new T.InstancedMesh(geometry, new T.MeshLambertMaterial({ flatShading: true }), own.length);
            mesh.frustumCulled = false;
            mesh.userData.shown = own;
            group.add(mesh);
            return mesh;
        });
        view = { bodies: next.bodies, links: next.links, owner: next.owner, shown, meshes, labels: [], group, position,
                 scale: focus.length === 3 ? 2.6 : 0.8 };
        drawBlocks();
        paint();
        renderCard();
        // The ranking is of the bodies that have just been composed.
        if (found) renderPanel();
        if (moveCamera) {
            const camera = stage.camera, target = stage.controls.target;
            if (room.width && room.height) { camera.aspect = room.width / room.height; camera.updateProjectionMatrix(); }
            A.living.form.frameCamera(camera, stage.controls, room.aspect, room.share);
            // The panels lie over the picture. It is not made smaller to fit between them (they are dragged narrower
            // or folded, and the picture is moved): it stands in the middle of what they and the bars leave free.
            const covered = A.living.panels.covered();
            const unit = 2 * camera.position.distanceTo(target) * Math.tan(camera.fov * Math.PI / 360) / room.height;
            const aside = (covered.right - covered.left) / 2 * unit, up = (room.top - room.bottom) / 2 * unit;
            camera.position.x += aside; target.x += aside;
            camera.position.y += up; target.y += up;
            // Fitted to the room as it is now: the next frame takes its size and has nothing to make up for.
            stage.size = [0, 0];
        }
    }

    /** What the header and the bars at the bottom leave of the picture's view: how much they cover, the shape of
     *  the rest (`aspect`) and its `share` of the view's height. */
    function freeRoom() {
        const whole = dom.canvas.getBoundingClientRect();
        if (!whole.width || !whole.height) return { width: 0, height: 0, top: 0, bottom: 0, aspect: 1.4, share: 1 };
        const top = Math.max(0, dom.hint.getBoundingClientRect().bottom - whole.top);
        const bottom = Math.max(0, whole.bottom - dom.legend.parentElement.getBoundingClientRect().top);
        const free = Math.max(whole.height / 3, whole.height - top - bottom);
        return { width: whole.width, height: whole.height, top, bottom, aspect: whole.width / free, share: free / whole.height };
    }

    /** The blocks of the opened system, module or class. */
    function opened() {
        const inside = new Set();
        map.bricks.forEach((brick, index) => {
            const unit = map.units[brick.unit];
            if (focus.length > 0 && unit.system !== focus[0]) return;
            if (focus.length > 1 && unit.module !== focus[1]) return;
            if (focus.length > 2 && brick.unit !== focus[2]) return;
            inside.add(index);
        });
        return inside;
    }

    /** What crosses the border of a set of blocks: who calls in, what is called outside, what travels on channels. */
    function border(members) {
        const into = new Map(), out = new Map(), shared = new Map(), entries = new Map();
        const why = wire => wire.name ? CHANNELS[wire.channel][0] + ' ' + wire.name : wire.channel === 7 ? 'callback' : '';
        map.wires.forEach(wire => {
            const from = members.has(wire.from), to = members.has(wire.to);
            if (from === to) return;
            const inside = from ? wire.from : wire.to, other = from ? wire.to : wire.from;
            if (!calling(wire.channel)) shared.set(other, (from ? 'to: ' : 'from: ') + why(wire));
            (from ? out : into).set(other, why(wire));
            if (to) entries.set(inside, (entries.get(inside) || 0) + 1);
        });
        return { into, out, shared, entries };
    }

    /** The name of the part a block outside the opened body belongs to. */
    function partOf(index) {
        const unit = map.units[map.bricks[index].unit];
        if (focus.length > 2 && unit.system === focus[0] && unit.module === focus[1]) return unit.name;
        const system = map.systems[unit.system];
        return focus.length > 1 && unit.system === focus[0] ? system.modules[unit.module] : system.name;
    }

    function ends(members) {
        const around = border(members);
        const group = list => {
            const parts = new Map();
            list.forEach(index => { const name = partOf(index); if (!parts.has(name)) parts.set(name, []); parts.get(name).push(index); });
            return Array.from(parts).map(([name, behind]) => [name, behind.length, behind]).sort((a, b) => b[1] - a[1]);
        };
        const own = kind => Array.from(members).filter(index => map.bricks[index].kind === kind);
        /** @type {any[]} */
        const inputs = group(Array.from(around.into.keys()));
        /** @type {any[]} */
        const outputs = group(Array.from(around.out.keys()));
        const screens = own(0);
        if (screens.length) inputs.unshift(['The person (screens, input)', screens.length, screens]);
        [[3, 'Files'], [4, 'Network and processes'], [1, 'The web page']].forEach(([kind, name]) => {
            const behind = own(kind);
            if (behind.length) outputs.unshift([name, behind.length, behind]);
        });
        STORES.forEach(([name], store) => {
            const uses = Array.from(members).filter(index => map.bricks[index].touches >> store & 1);
            if (uses.length) outputs.unshift([name, uses.length, uses]);
        });
        return { around, inputs, outputs };
    }

    function renderChrome() {
        if (!dom) return;
        Array.from(dom.modes.children).forEach((button, i) => button.classList.toggle('on', i === mode));
        dom.hint.textContent = HINTS[mode];
        dom.host.classList.toggle('living-flat', flat());
        dom.host.classList.toggle('living-apps', mode === APPS);
        lit = chosenSystems();
        if (A.living.tools) A.living.tools.chrome(dom);
        if (map) {
            renderSieve();
            renderLegend();
            dom.crumbs.textContent = '';
            renderCrumbs();
            stale = true;
        }
        renderPanel();
        // A panel that came or went leaves the other another room.
        A.living.panels.fit();
    }

    /** The IN / OUT card belongs to the form, and follows what is drawn. */
    function renderCard() {
        if (!dom) return;
        const shown = formShown(), open = A.living.panels.open('left');
        dom.io.hidden = !shown;
        dom.host.classList.toggle('living-carded', shown && open);
        dom.ioBody.hidden = !open;
        if (shown && open) A.living.form.card(dom.ioBody);
        A.living.panels.fit();
        stale = true;
    }

    function renderCrumbs() {
        const names = ['Whole program'];
        if (focus.length > 0) names.push(map.systems[focus[0]].name);
        if (focus.length > 1) names.push(map.systems[focus[0]].modules[focus[1]]);
        if (focus.length > 2) names.push(map.units[focus[2]].name);
        names.forEach((name, depth) => {
            const button = element('button', dom.crumbs, depth === names.length - 1 && !picked ? 'on' : '', name);
            button.addEventListener('click', () => { focus = focus.slice(0, depth); picked = null; rebuild(true); });
        });
        const step = (name, choice) => element('button', dom.crumbs, 'living-chosen', name).addEventListener('click', () => choosePart(choice));
        const brickName = index => map.units[map.bricks[index].unit].name + '.' + map.bricks[index].name;
        const body = index => view && view.bodies[index] ? view.bodies[index].name : '';
        if (!picked) return;
        if (picked.brick !== undefined) step(brickName(picked.brick), picked);
        else if (picked.body !== undefined) step(view && view.owner[picked.body] ? view.owner[picked.body].name : '', picked);
        else if (picked.edge) step(body(picked.edge[0]) + ' → ' + body(picked.edge[1]), picked);
        else if (picked.end) step(A.living.form.ends.find(end => end.key === picked.end).name, picked);
        else if (picked.message) step(brickName(picked.message.from) + ' → ' + map.bricks[picked.message.to].name, picked);
    }

    /** The filters: each group lists what the picture is made of, all of it on until switched off. */
    function renderSieve() {
        const count = off.channels.size + off.ends.size + off.systems.size + off.parts.size;
        dom.toggle.textContent = count ? 'Filters · ' + count + ' off' : 'Filters';
        dom.toggle.classList.toggle('on', sieveOpen);
        const scroll = dom.sieve.scrollTop;
        dom.sieve.textContent = '';
        dom.sieve.hidden = !sieveOpen;
        if (!sieveOpen) return;
        const changed = () => { renderChrome(); if (view) { drawBlocks(); paint(); } renderCard(); };
        const group = (title, set, items) => {
            const box = element('section', dom.sieve);
            const head = element('header', box, '', title);
            element('button', head, '', 'All').addEventListener('click', () => { set.clear(); changed(); });
            element('button', head, '', 'None').addEventListener('click', () => { items.forEach(item => set.add(item.id)); changed(); });
            items.forEach(item => {
                const line = element('div', box);
                const mark = element('label', line);
                const check = element('input', mark);
                check.type = 'checkbox';
                check.checked = !set.has(item.id);
                check.addEventListener('change', () => { if (check.checked) set.delete(item.id); else set.add(item.id); changed(); });
                element('i', mark).style.background = item.color || 'transparent';
                mark.appendChild(document.createTextNode(item.name));
                if (item.hint) mark.title = item.hint;
                element('span', mark, '', item.count.toLocaleString('en'));
                element('button', line, 'living-only', 'only').addEventListener('click', () => {
                    set.clear();
                    items.forEach(other => { if (other !== item) set.add(other.id); });
                    changed();
                });
            });
        };
        group('Connections', off.channels, CHANNELS.map(([name, color], i) => ({ id: name, name, color,
            count: map.wires.reduce((sum, wire) => sum + (wire.channel === i ? 1 : 0), 0) })).filter(item => item.count));
        if (mode === FORM && A.living.form) group('In and out', off.ends, A.living.form.ends.filter(end => !end.key.startsWith('outside') || focus.length)
            .map(end => ({ id: end.key, name: (end.side === 'in' ? 'In: ' : 'Out: ') + end.name, color: end.color,
                count: end.key.startsWith('outside') ? 0 : map.bricks.reduce((sum, brick, i) => sum + (end.has(i) ? 1 : 0), 0) }))
            .filter(item => item.count || item.id.startsWith('outside')));
        group('Systems', off.systems, SYSTEMS.map(([name, color, hint], i) => ({ id: name, name, color, hint,
            count: map.bricks.reduce((sum, brick) => sum + (brick.systems >> i & 1), 0) })).filter(item => item.count));
        group('Parts', off.parts, map.systems.map((system, number) => ({ id: system.name, name: system.name,
            color: 'hsl(' + number * 47 % 360 + ', 62%, 58%)',
            count: map.bricks.reduce((sum, brick) => sum + (map.units[brick.unit].system === number ? 1 : 0), 0) })));
        dom.sieve.scrollTop = scroll;
    }

    /** What the marks mean: the lines between the parts and the shapes of the blocks. */
    function renderLegend() {
        dom.legend.textContent = '';
        const item = (name, color, cls) => {
            const node = element('span', dom.legend);
            element('i', node, cls).style.borderColor = color;
            node.appendChild(document.createTextNode(name));
        };
        CHANNELS.forEach(([name, color], i) => { if (map.wires.some(wire => wire.channel === i)) item(name, color, 'living-line'); });
        ['▪ simple', '◆ branching', '✸ tangled', 'bigger = longer'].forEach(name => element('span', dom.legend, '', name));
    }

    /** What the assistant says the element is about, asked once it has stayed selected for a moment. */
    function about(container, title, parts) {
        if (!parts.length) return;
        const key = title + ':' + parts.length + ':' + parts[0].path + ':' + parts[0].line;
        const box = element('div', container, 'living-about');
        const known = explained.get(key);
        clearTimeout(wanting);
        if (known) {
            const render = window['markdownit'] && window['mvKit'];
            if (render && known.text) box.innerHTML = window['mvKit'].sanitizeHtml(window['markdownit']({ html: false }).render(known.text), 'markdown');
            else box.textContent = known.text || known.error;
            return;
        }
        box.textContent = 'Reading its code to say what it is about…';
        wanting = setTimeout(() => A.post('livingExplain', { query: JSON.stringify({ key, title, parts }) }), 700);
    }

    /** The source of the most involved blocks of a set. */
    const partsOf = members => Array.from(members).sort((a, b) => map.bricks[b].branches - map.bricks[a].branches).slice(0, 60)
        .map(index => ({ path: map.files[map.bricks[index].file], line: map.bricks[index].line, end: map.bricks[index].end }));

    /** Whatever is opened or selected has its card; an opened body shows it at once. */
    function renderPanel() {
        dom.panel.textContent = '';
        dom.panel.hidden = !flat() && !map;
        dom.panel.style.setProperty('--tone', toneOf());
        if (mode !== FORM && dom.io) { dom.io.hidden = true; dom.host.classList.remove('living-carded'); }
        if (mode === APPS) { A.living.system.panel(dom.panel); return; }
        if (mode === BOARD) { renderNode(); return; }
        if (!map) return;
        if (picked && (picked.edge || picked.end || picked.message)) { A.living.form.panel(dom.panel, picked); return; }
        if (picked) { renderPicked(); return; }
        if (A.living.tools && A.living.tools.panel(dom.panel)) return;
        if (asking || found) { renderFound(); return; }
        const names = [focus.length ? map.systems[focus[0]].name : 'Whole program'];
        if (focus.length > 1) names.push(map.systems[focus[0]].modules[focus[1]]);
        if (focus.length > 2) names.push(map.units[focus[2]].name);
        element('b', dom.panel, '', names[names.length - 1]);
        if (!focus.length && A.living.tools) A.living.tools.entrances(dom.panel);
        if (focus.length) about(dom.panel, names.join(' / '), partsOf(opened()));
        card(opened(), focus.length);
        if (focus.length && A.living.tools) A.living.tools.group(dom.panel, focus);
    }

    /** The colour of the body what the panel tells about stands in. */
    function toneOf() {
        if (!picked || !view || !A.living.form) return '#7aa2ff';
        const index = picked.brick ?? picked.body ?? (picked.message && picked.message.to);
        if (index !== undefined && index !== null) return A.living.form.colorFor(index);
        const body = picked.edge ? view.bodies[picked.edge[0]] : null;
        if (body) return A.living.form.bodyColor(body);
        const end = A.living.form.ends.find(item => item.key === picked.end);
        return end ? end.color : '#7aa2ff';
    }

    /** The code of one block, asked of the app once. */
    function source(container, index) {
        const brick = map.bricks[index];
        element('h4', container, '', 'Code · ' + map.files[brick.file] + ':' + brick.line);
        const text = sources.get(index);
        if (text === undefined) {
            sources.set(index, null);
            A.post('livingSource', { brick: index });
        }
        element('pre', container, 'living-code', text || 'Reading…');
    }

    function gotSource(found) {
        sources.set(found.brick, found.text);
        renderChrome();
    }

    function section(title, count, open) {
        const details = element('details', dom.panel);
        details.open = open !== false;
        element('summary', details, '', title + (count === undefined ? '' : ' (' + count.toLocaleString('en') + ')'));
        return details;
    }

    function row(parent, name, detail, run, hint) {
        const node = element('div', parent, run ? 'living-hit' : 'living-row', name);
        if (detail) element('span', node, '', detail);
        if (hint) node.title = hint;
        if (run) node.addEventListener('click', run);
        return node;
    }

    /** The first of a long list, and a line that brings the rest. */
    function every(parent, list, limit, draw) {
        list.slice(0, limit).forEach(draw);
        if (list.length <= limit) return;
        const rest = element('div', parent, 'living-hit living-more', 'Show all ' + list.length.toLocaleString('en'));
        rest.addEventListener('click', () => { rest.remove(); list.slice(limit).forEach(draw); });
    }

    function brickRows(parent, entries, limit) {
        every(parent, entries, limit, ([index, why]) => {
            const brick = map.bricks[index];
            const node = row(parent, map.units[brick.unit].name + '.' + brick.name, why, () => select(index), map.files[brick.file] + ':' + brick.line);
            if (A.living.form) node.style.borderLeft = '3px solid ' + A.living.form.colorFor(index);
        });
    }

    /** One input or output: opened, it lists every function behind it and what each is connected to inside. */
    function endOf(parent, side, [name, count, behind], inside) {
        const details = element('details', parent);
        element('summary', details, '', name + ' (' + count.toLocaleString('en') + ')');
        let filled = false;
        const fill = () => {
            if (filled || !details.open) return;
            filled = true;
            brickRows(details, behind.map(index => [index, Array.from(inside.get(index) || []).join(', ')]), 40);
        };
        details.addEventListener('toggle', fill);
        if (wanted === side + ':' + name) {
            details.open = true;
            fill();
            setTimeout(() => details.scrollIntoView({ block: 'start' }), 0);
        }
    }

    /** Every event, hook and route the blocks send or wait for, with who is on the other side. */
    function spoken(members) {
        /** @type {Map<string, {signal: any, bricks: number[]}>} */
        const names = new Map();
        members.forEach(index => map.bricks[index].signals.forEach(signal => {
            const key = signal.sends + ':' + signal.channel + ':' + signal.name;
            if (!names.has(key)) names.set(key, { signal, bricks: [] });
            names.get(key).bricks.push(index);
        }));
        /** @type {Map<string, Set<string>>} */
        const other = new Map();
        map.wires.forEach(wire => {
            if (!wire.name) return;
            [{ mine: wire.from, theirs: wire.to, sends: true }, { mine: wire.to, theirs: wire.from, sends: false }].forEach(({ mine, theirs, sends }) => {
                if (!members.has(mine)) return;
                const key = sends + ':' + wire.channel + ':' + wire.name;
                if (!other.has(key)) other.set(key, new Set());
                other.get(key).add(map.units[map.bricks[theirs].unit].name);
            });
        });
        [{ sends: true, title: 'Sends: events, hooks, requests' }, { sends: false, title: 'Waits for: events, hooks, routes' }].forEach(({ sends, title }) => {
            const list = Array.from(names.keys()).filter(key => names.get(key).signal.sends === sends)
                .sort((a, b) => Number(other.has(b)) - Number(other.has(a)) || names.get(a).signal.name.localeCompare(names.get(b).signal.name));
            if (!list.length) return;
            const box = section(title, list.length, list.length < 30);
            every(box, list, 60, key => {
                const item = names.get(key);
                const there = other.has(key) ? (sends ? 'received by ' : 'sent by ') + Array.from(other.get(key)).slice(0, 4).join(', ')
                    : 'the other side was not found in the code';
                row(box, CHANNELS[item.signal.channel][0] + ' · ' + item.signal.name, there, () => select(item.bricks[0]));
            });
        });
    }

    function stores(list) {
        STORES.forEach(([name, color], store) => {
            const users = list.filter(index => map.bricks[index].touches >> store & 1);
            if (!users.length) return;
            const box = section(name, users.length, false);
            box.firstChild.style.color = color;
            brickRows(box, users.map(index => {
                const brick = map.bricks[index];
                return [index, brick.touchSigns[[0, 1, 2, 3].filter(n => n < store && brick.touches >> n & 1).length]];
            }), 40);
        });
    }

    /** What each call to a model is made of: who makes it, with which model and settings, and what it is told. */
    function models(list) {
        const calls = list.filter(index => map.bricks[index].prompts.length || map.bricks[index].aiSettings.length);
        if (!calls.length) return;
        const box = section('AI calls: model, settings, prompt', calls.length, list.length === 1 || calls.length < 6);
        box.firstChild.style.color = '#35d6ff';
        calls.sort((a, b) => map.bricks[b].prompts.length - map.bricks[a].prompts.length).forEach(index => {
            const brick = map.bricks[index];
            const node = row(box, map.units[brick.unit].name + '.' + brick.name, '', () => select(index), map.files[brick.file] + ':' + brick.line);
            element('span', node, '', brick.aiSettings.length ? brick.aiSettings.join(' · ') : 'no model or settings written here');
            brick.prompts.forEach(prompt => {
                const text = element('details', box);
                text.open = list.length === 1;
                element('summary', text, '', 'Prompt ' + prompt.name);
                element('pre', text, '', prompt.text);
            });
        });
        if (calls.length > 25) element('span', box, '', '… ' + (calls.length - 25) + ' more');
    }

    /** Classes, modules, inputs, outputs and interfaces of a set of blocks. `depth`: 1 system, 2 module, 3 class. */
    function card(members, depth, path = focus) {
        const list = Array.from(members);
        const units = new Map();
        list.forEach(index => {
            const number = map.bricks[index].unit;
            if (!units.has(number)) units.set(number, []);
            units.get(number).push(index);
        });
        const files = new Set(list.map(index => map.bricks[index].file));
        const lines = list.reduce((sum, index) => sum + map.bricks[index].end - map.bricks[index].line + 1, 0);
        const classes = Array.from(units).filter(([number]) => map.units[number].isClass).sort((a, b) => b[1].length - a[1].length);
        element('span', dom.panel, '', list.length.toLocaleString('en') + ' functions · ' + classes.length + ' classes · ' +
            files.size + ' files · ' + lines.toLocaleString('en') + ' lines');
        const docs = classes.map(([number]) => map.units[number]).filter(unit => unit.doc).slice(0, depth === 3 ? 1 : 3);
        docs.forEach(unit => element('p', dom.panel, 'living-doc', (depth === 3 ? '' : unit.name + ': ') + unit.doc));

        const { around, inputs, outputs } = ends(members);
        /** @type {Map<number, Set<string>>} */
        const inside = new Map();
        map.wires.forEach(wire => {
            const from = members.has(wire.from);
            if (from === members.has(wire.to)) return;
            const other = from ? wire.to : wire.from, mine = map.bricks[from ? wire.from : wire.to];
            if (!inside.has(other)) inside.set(other, new Set());
            inside.get(other).add((from ? 'from ' : 'calls ') + mine.name);
        });
        const input = section('Inputs', inputs.length);
        inputs.forEach(item => endOf(input, 'IN', item, inside));
        if (around.into.size) brickRows(section('Called from outside by', around.into.size, false), Array.from(around.into), 40);
        const output = section('Outputs', outputs.length);
        outputs.forEach(item => endOf(output, 'OUT', item, inside));
        if (around.out.size) brickRows(section('Calls outside', around.out.size, false), Array.from(around.out), 40);
        spoken(members);
        stores(list);
        models(list);

        const faces = Array.from(around.entries).sort((a, b) => b[1] - a[1]);
        if (faces.length) {
            const face = section('Interfaces: called from outside', faces.length);
            every(face, faces, 30, ([index, count]) => {
                const brick = map.bricks[index];
                const node = row(face, brick.signature || brick.name, map.units[brick.unit].name + ' · used ' + count + '×', () => select(index));
                if (brick.doc) element('span', node, '', brick.doc);
            });
        }
        const bases = new Set();
        units.forEach((_, number) => {
            const unit = map.units[number];
            unit.inherits.forEach(i => bases.add(map.units[i].name));
            unit.bases.forEach(name => bases.add(name));
        });
        if (bases.size) row(section('Implements and inherits', bases.size, false), Array.from(bases).join(', '));

        const entries = Array.from(files).filter(file => map.programs.indexOf(map.files[file]) >= 0);
        if (entries.length) { const box = section('Programs that start here', entries.length); entries.forEach(file => row(box, map.files[file], '', () => A.post('openFile', { path: map.files[file] }))); }
        if (depth === 0) {
            const systems = section('Parts', map.systems.length);
            map.systems.forEach((system, number) => {
                const size = list.filter(index => map.units[map.bricks[index].unit].system === number).length;
                row(systems, system.name, size.toLocaleString('en') + ' functions · ' + system.modules.length + ' modules', () => dive([number]));
            });
        }
        const hard = list.slice().sort((a, b) => map.bricks[b].branches - map.bricks[a].branches).filter(index => map.bricks[index].branches > 9);
        if (hard.length) brickRows(section('Hardest functions', hard.length, false), hard.map(index => [index, map.bricks[index].branches + ' decisions']), 15);
        const tested = list.filter(index => map.bricks[index].systems >> 16 & 1).length;
        row(section('Tests', tested, false), tested.toLocaleString('en') + ' of ' + list.length.toLocaleString('en') + ' functions are called by a test directly');
        if (depth === 1) {
            const modules = section('Modules', map.systems[path[0]].modules.length);
            map.systems[path[0]].modules.forEach((name, number) => {
                const size = list.filter(index => map.units[map.bricks[index].unit].module === number).length;
                if (size) row(modules, name, size.toLocaleString('en') + ' functions', () => dive([path[0], number]));
            });
        }
        if (depth < 3) {
            const table = section('Classes', classes.length);
            every(table, classes, 30, ([number, own]) => {
                const unit = map.units[number];
                const node = row(table, unit.name, own.length + ' methods' + (unit.state.length ? ' · keeps ' + unit.state.slice(0, 5).join(', ') : ''),
                    () => dive([unit.system, unit.module, number]));
                if (unit.doc) element('span', node, '', unit.doc);
            });
        } else {
            const unit = map.units[path[2]];
            if (unit.state.length) row(section('State', unit.state.length), unit.state.join(', '));
            if (unit.holds.length) row(section('Holds', unit.holds.length), unit.holds.map(i => map.units[i].name).join(', '));
            const methods = section('Methods', list.length);
            every(methods, list.sort((a, b) => map.bricks[a].line - map.bricks[b].line), 80, index => {
                const brick = map.bricks[index];
                const node = row(methods, brick.signature || brick.name, (brick.end - brick.line + 1) + ' lines · ' + brick.branches + ' decisions', () => select(index));
                if (brick.doc) element('span', node, '', brick.doc);
            });
        }
        const serving = SYSTEMS.map(([name], i) => [name, list.filter(index => map.bricks[index].systems >> i & 1).length]).filter(item => item[1]);
        if (serving.length) row(section('Systems', serving.length, false), serving.map(item => item[0] + ' ' + item[1]).join(', '));
        const made = KINDS.map((name, k) => [name, list.filter(index => map.bricks[index].kind === k).length]).filter(item => item[1]);
        row(section('Made of', undefined, false), made.map(item => item[0] + ' ' + item[1]).join(', '));
        const sources = section('Files', files.size, false);
        every(sources, Array.from(files), 40, file => row(sources, map.files[file], '', () => A.post('openFile', { path: map.files[file] })));
    }

    /** Opens a part of the program on the picture; the deployment board has no parts, so the form shows it. */
    function dive(path) {
        focus = path;
        picked = null;
        if (flat()) mode = FORM;
        rebuild(true);
    }

    const openSource = brick => A.post('openFile', { path: map.files[brick.file], line: brick.line, endLine: brick.end });

    /** The selected element: a function, or a whole body of the current level. */
    function renderPicked() {
        const single = picked.brick !== undefined;
        const body = single ? null : view && view.owner[picked.body];
        if (!single && !body) return;
        const action = (name, run) => element('button', dom.panel, '', name).addEventListener('click', run);
        const close = () => action('Close', () => choosePart(null));
        if (!single) {
            element('b', dom.panel, '', body.name);
            action('Dive in', () => open(picked.body));
            close();
            about(dom.panel, body.name, partsOf(body.bricks));
            const path = pathOf(body);
            card(new Set(body.bricks), path.length, path);
            if (A.living.tools) A.living.tools.group(dom.panel, path);
            return;
        }
        const brick = map.bricks[picked.brick], unit = map.units[brick.unit];
        element('b', dom.panel, '', brick.name);
        element('span', dom.panel, '', (unit.isClass ? 'method of class ' : 'free function of ') + unit.name + ' · ' + KINDS[brick.kind]);
        element('code', dom.panel, '', brick.signature);
        if (brick.doc) element('p', dom.panel, 'living-doc', brick.doc);
        element('span', dom.panel, '', map.files[brick.file] + ':' + brick.line + ' · ' + (brick.end - brick.line + 1) +
            ' lines · ' + brick.branches + ' decisions (' + FORMS[formOf(brick)][0] + ')');
        action('Open code', () => openSource(brick));
        close();
        if (A.living.tools) A.living.tools.brick(dom.panel, picked.brick);
        about(dom.panel, unit.name + '.' + brick.name, partsOf([picked.brick]));
        const around = border(new Set([picked.brick]));
        if (around.into.size) brickRows(section('Inputs: called by', around.into.size), Array.from(around.into), 40);
        if (around.out.size) brickRows(section('Outputs: calls', around.out.size), Array.from(around.out), 40);
        if (around.shared.size) brickRows(section('Shares a channel with', around.shared.size), Array.from(around.shared), 40);
        const carriers = CHANNELS.slice(0, 6).filter((c, i) => brick.channels >> i & 1).map(c => c[0]);
        if (carriers.length) row(section('Speaks', carriers.length), carriers.join(', '));
        spoken(new Set([picked.brick]));
        stores([picked.brick]);
        models([picked.brick]);
        const serves = SYSTEMS.filter((system, i) => brick.systems >> i & 1).map((system, n) => system[0] + ' — ' + brick.signs[n]);
        if (serves.length) { const list = section('Systems', serves.length); serves.forEach(line => row(list, line)); }
        if (A.living.form) {
            element('h4', dom.panel, '', 'Protection');
            element('span', dom.panel, '', A.living.form.guardLine(picked.brick));
        }
        source(dom.panel, picked.brick);
    }

    /** The answer to a search: the components on the picture by how much of each is about it. */
    function renderFound() {
        if (asking) { element('b', dom.panel, '', asking); return; }
        element('b', dom.panel, '', '“' + found.query + '”');
        if (found.note) element('span', dom.panel, '', found.note);
        element('span', dom.panel, '', 'looked for: ' + found.terms.join(', '));
        if (found.rating) element('span', dom.panel, 'living-rating', 'The assistant is rating the components…');
        if (found.ratingError) element('span', dom.panel, 'living-rating', 'Not rated: ' + found.ratingError);
        const direct = Array.from(found.hits.values()).filter(hit => hit.weight).length;
        element('span', dom.panel, '', direct.toLocaleString('en') + ' functions mention it, ' +
            (found.hits.size - direct).toLocaleString('en') + ' more call them or are called by them');
        element('button', dom.panel, '', 'Clear').addEventListener('click', () => { dom.input.value = ''; forget(); });
        if (!view) return;
        const list = ranked(), about = list.filter(item => item.value);
        element('h4', dom.panel, '', about.length ? 'Relevance, part by part' : 'Nothing at this level is about it');
        const most = Math.max(...about.map(item => item.value));
        const judged = about.some(item => item.rated);
        about.slice(0, 40).forEach((item, position) => {
            if (judged && !item.rated && (!position || about[position - 1].rated))
                element('h4', dom.panel, '', 'Not rated by the assistant: share found in the code');
            const card = element('div', dom.panel, 'living-ranked');
            const head = element('div', card, 'living-hit living-ranked-head', item.body.name);
            element('em', head, '', badge(item));
            head.addEventListener('click', () => open(item.body.bricks[0]));
            element('i', element('div', card, 'living-bar'), '').style.width = Math.max(2, 100 * item.value / most) + '%';
            if (item.rated && item.rated.why) element('span', card, 'living-why', item.rated.why);
            element('span', card, '', (item.rated ? 'in the code ' + percent(item.share) + ' · ' : '') +
                item.matched.toLocaleString('en') + ' of ' + item.total.toLocaleString('en') + ' functions · ' +
                percent(item.ofAll) + ' of all about it');
            item.body.bricks.filter(matched).sort((a, b) => found.hits.get(b).weight - found.hits.get(a).weight
                || map.bricks[b].branches - map.bricks[a].branches).slice(0, 3).forEach(index => {
                const brick = map.bricks[index];
                const row = element('div', card, 'living-hit living-example', map.units[brick.unit].name + '.' + brick.name);
                row.title = map.files[brick.file] + ':' + brick.line + ' — ' + found.hits.get(index).why;
                row.addEventListener('click', () => openSource(brick));
            });
        });
        if (about.length > 40) element('span', dom.panel, '', '… ' + (about.length - 40).toLocaleString('en') + ' more are lit on the picture');
        const only = list.filter(item => !item.value && item.connected);
        if (only.length) element('span', dom.panel, '', 'Only call or are called by these: ' +
            only.slice(0, 30).map(item => item.body.name).join(', ') + (only.length > 30 ? '…' : ''));
    }

    // ---- deployment: one left-to-right pipeline per way of shipping, on a flat board ----

    const SHIPPED = ['published to', 'deployed to'];

    function deployment() {
        const snapshot = A.ui && A.ui.payload && A.ui.payload.snapshot;
        return snapshot && snapshot.views.find(v => v.id === 'deployment') || null;
    }
    const busy = () => Boolean(A.ui && A.ui.payload && A.ui.payload.busy);
    const sheetKey = () => mode === APPS ? A.living.system.key() : JSON.stringify([deployment(), busy()]);

    function shipping() {
        const data = deployment();
        const nodes = data ? data.nodes.filter(node => node.kind !== 'root') : [];
        const byId = new Map(nodes.map(node => [node.id, node]));
        const edges = (data && data.edges || []).filter(edge => byId.has(edge.source) && byId.has(edge.target));
        const children = (node, kind) => nodes.filter(child => child.parent === node.id && child.kind === kind);
        const running = node => !['job', 'step', 'artifact', 'moduleRef'].includes(node.kind);
        /** The ends a node ships to: published or deployed. */
        const targets = node => edges.filter(edge => edge.source === node.id && SHIPPED.includes(edge.label)).map(edge => byId.get(edge.target));
        const produced = job => edges.filter(edge => edge.source === job.id && byId.get(edge.target).kind === 'artifact').map(edge => byId.get(edge.target));
        /** What a running element talks to, and what talks to it. */
        const talks = node => edges.filter(edge => (edge.source === node.id || edge.target === node.id)
            && running(byId.get(edge.source)) && running(byId.get(edge.target)))
            .map(edge => ({ other: byId.get(edge.source === node.id ? edge.target : edge.source), out: edge.source === node.id, label: edge.label || '' }));
        return { nodes, byId, edges, children, running, targets, produced, talks };
    }

    const openAt = node => A.post('openFile', node.line ? { path: node.path, line: node.line, endLine: node.line } : { path: node.path });
    const place2 = node => node.path + (node.line ? ':' + node.line : '');

    function choose(id) {
        picked = id ? { node: id } : null;
        dom.sheet.querySelectorAll('.living-card').forEach(card => card.classList.toggle('on', card.dataset.node === id));
        renderChrome();
    }

    function box(parent, node) {
        const card = element('div', parent, 'living-card ' + node.kind + (picked && picked.node === node.id ? ' on' : ''));
        card.dataset.node = node.id;
        element('i', card, '', node.kind);
        element('b', card, '', node.name);
        if (node.tech) element('span', card, '', node.kind === 'job' ? 'on: ' + node.tech : node.tech);
        const link = element('span', card, node.path ? 'living-source' : 'living-missing', node.path ? place2(node) : 'source: not found');
        if (node.path) link.addEventListener('click', event => { event.stopPropagation(); openAt(node); });
        card.addEventListener('click', () => choose(node.id));
        return card;
    }

    const missing = (parent, what) => element('div', parent, 'living-card living-none', what + ': not found');
    const arrow = (parent, text) => element('div', parent, 'living-arrow', (text ? text + ' ' : '') + '→');
    const column = (parent, title) => {
        const node = element('div', parent, 'living-column');
        if (title) element('h4', node, '', title);
        return node;
    };

    /** The programs and modules an element is made of, each opening its code. */
    function modulesOf(graph, nodes) {
        const found = new Map();
        nodes.forEach(node => {
            if (node) graph.children(node, 'moduleRef').forEach(part => found.set(part.path || part.name, part));
        });
        return Array.from(found.values());
    }

    function destination(parent, graph, node) {
        const row = element('div', parent, 'living-way-row');
        box(column(row), node);
        const peers = column(row, 'talks to there');
        const links = graph.talks(node);
        links.forEach(link => {
            element('small', peers, '', (link.out ? '→ ' : '← ') + (link.label || 'protocol not found'));
            box(peers, link.other);
        });
        if (!links.length) missing(peers, 'Connections');
    }

    function pipeline(parent, graph, job, artifacts) {
        const made = job ? graph.targets(job) : [];
        const all = artifacts.concat(made, ...artifacts.map(graph.targets));
        const row = element('div', parent, 'living-pipe');
        const what = column(row, 'what');
        const inputs = job ? graph.edges.filter(edge => edge.target === job.id).map(edge => graph.byId.get(edge.source)).filter(node => node.kind !== 'step') : [];
        const parts = modulesOf(graph, [job, ...inputs, ...all]);
        inputs.forEach(node => box(what, node));
        parts.forEach(part => {
            const chip = element('div', what, 'living-card moduleRef', part.name);
            if (part.path) { element('span', chip, 'living-source', part.path); chip.addEventListener('click', () => openAt(part)); }
        });
        if (!parts.length && !inputs.length) missing(what, 'Programs');
        arrow(row);
        const by = column(row, 'built by');
        if (job) {
            const card = box(by, job);
            const steps = graph.children(job, 'step');
            const list = element('ol', card);
            steps.forEach(step => {
                const item = element('li', list, step.path ? 'living-source' : '', step.name);
                if (!step.path) return;
                item.title = place2(step);
                item.addEventListener('click', event => { event.stopPropagation(); openAt(step); });
            });
            if (!steps.length) element('span', card, 'living-missing', 'steps: not found');
        } else {
            missing(by, 'Build');
        }
        arrow(row);
        const out = column(row);
        artifacts.forEach(artifact => {
            const line = element('div', out, 'living-out');
            box(column(line, 'artifact'), artifact);
            const targets = graph.targets(artifact);
            const label = targets.length ? (graph.edges.find(edge => edge.source === artifact.id && SHIPPED.includes(edge.label)) || {}).label : '';
            arrow(line, label);
            const to = column(line, 'goes to' + (job ? ' · on: ' + (job.tech || 'trigger not found') : ''));
            targets.forEach(node => destination(to, graph, node));
            if (!targets.length) missing(to, 'Where it goes');
        });
        if (made.length) {
            const line = element('div', out, 'living-out');
            const to = column(line, 'goes to · on: ' + (job.tech || 'trigger not found'));
            made.forEach(node => destination(to, graph, node));
        }
        if (!artifacts.length && !made.length) missing(column(out, 'artifact'), 'Artifact');
    }

    function board(fitIt) {
        say('');
        clearScene();
        view = null;
        dom.labels.textContent = '';
        dom.tip.style.display = 'none';
        dom.sheet.textContent = '';
        drawn = sheetKey();
        if (mode === APPS) {
            A.living.system.draw(dom.sheet);
            renderPanel();
            if (fitIt) fitSheet(); else moveSheet();
            return;
        }
        const graph = shipping();
        const jobs = graph.nodes.filter(node => node.kind === 'job');
        const orphans = graph.nodes.filter(node => node.kind === 'artifact' && !jobs.some(job => graph.produced(job).includes(node)));
        if (!jobs.length && !orphans.length) {
            const empty = element('div', dom.sheet, 'living-empty');
            element('p', empty, '', deployment() ? 'This deployment map says nothing about how the program is built and shipped.'
                : 'How this program is built and shipped is not mapped yet.');
            const run = element('button', empty, '', busy() ? 'Analysis is running…' : 'Run analysis');
            run.disabled = busy();
            run.addEventListener('click', () => { run.disabled = true; run.textContent = 'Analysis is running…'; A.post('analyze'); });
        }
        jobs.forEach(job => pipeline(dom.sheet, graph, job, graph.produced(job)));
        orphans.forEach(artifact => pipeline(dom.sheet, graph, null, [artifact]));
        // What runs and no pipeline leads to, directly or as a peer of one that is shipped.
        const shipped = new Set(graph.edges.filter(edge => SHIPPED.includes(edge.label)).map(edge => graph.byId.get(edge.target)));
        shipped.forEach(node => graph.talks(node).forEach(link => shipped.add(link.other)));
        const rest = graph.nodes.filter(node => graph.running(node) && !shipped.has(node));
        if (rest.length) {
            element('h3', dom.sheet, '', 'Runs, but no way of shipping it was found');
            const list = element('div', dom.sheet, 'living-rest');
            rest.forEach(node => {
                const cell = column(list);
                box(cell, node);
                graph.talks(node).forEach(link => element('small', cell, '', (link.out ? '→ ' : '← ') + link.other.name + (link.label ? ' · ' + link.label : '')));
                modulesOf(graph, [node]).forEach(part => {
                    const chip = element('small', cell, part.path ? 'living-source' : '', part.name);
                    if (part.path) chip.addEventListener('click', () => openAt(part));
                });
            });
        }
        renderPanel();
        if (fitIt) fitSheet(); else moveSheet();
    }

    const moveSheet = () => { dom.sheet.style.transform = 'translate(' + sheet.x + 'px, ' + sheet.y + 'px) scale(' + sheet.scale + ')'; };

    function fitSheet() {
        const room = dom.host.clientWidth - dom.panel.offsetWidth - 46;
        sheet.scale = room > 0 && dom.sheet.offsetWidth ? Math.max(0.5, Math.min(1, room / dom.sheet.offsetWidth)) : 1;
        sheet.x = 16;
        sheet.y = 96;
        moveSheet();
    }

    /** A plain drag moves the board and the wheel zooms it around the pointer; a drag never counts as a click. */
    function movable(area) {
        let from = null, dragged = false;
        area.addEventListener('pointerdown', event => {
            dragged = false;
            from = event.button === 0 ? { x: event.clientX, y: event.clientY, left: sheet.x, top: sheet.y } : null;
        });
        area.addEventListener('pointermove', event => {
            if (!from) return;
            const dx = event.clientX - from.x, dy = event.clientY - from.y;
            if (!dragged && Math.hypot(dx, dy) < 5) return;
            if (!dragged) { dragged = true; area.setPointerCapture(event.pointerId); area.classList.add('dragging'); }
            sheet.x = from.left + dx;
            sheet.y = from.top + dy;
            moveSheet();
        });
        const drop = () => { from = null; area.classList.remove('dragging'); };
        area.addEventListener('pointerup', drop);
        area.addEventListener('pointercancel', drop);
        area.addEventListener('click', event => {
            if (dragged) { event.stopPropagation(); dragged = false; return; }
            if (event.target === area && picked) choose(null);
        }, true);
        area.addEventListener('wheel', event => {
            event.preventDefault();
            const rect = area.getBoundingClientRect();
            const x = event.clientX - rect.left, y = event.clientY - rect.top;
            const delta = event.deltaY * (event.deltaMode === 1 ? 16 : 1) * (event.ctrlKey ? 6 : 1);
            const scale = Math.max(0.2, Math.min(3, sheet.scale * Math.exp(-delta * 0.0015)));
            sheet.x = x - (x - sheet.x) * scale / sheet.scale;
            sheet.y = y - (y - sheet.y) * scale / sheet.scale;
            sheet.scale = scale;
            moveSheet();
        }, { passive: false });
    }

    /** The full card of the selected element of the deployment board. */
    function renderNode() {
        const graph = shipping();
        const node = picked && picked.node ? graph.byId.get(picked.node) : null;
        if (!node) {
            element('b', dom.panel, '', 'Deployment');
            element('span', dom.panel, '', 'Ways of shipping: ' + graph.nodes.filter(n => n.kind === 'job').length +
                ' · things that run: ' + graph.nodes.filter(graph.running).length);
            element('span', dom.panel, '', 'Click a card to see it in full.');
            return;
        }
        const action = (name, run) => element('button', dom.panel, '', name).addEventListener('click', run);
        element('b', dom.panel, '', node.name);
        const parent = graph.byId.get(node.parent);
        element('span', dom.panel, '', node.kind + (node.tech ? ' · ' + (node.kind === 'job' ? 'on: ' : '') + node.tech : '') + (parent ? ' · inside ' + parent.name : ''));
        if (node.summary) element('p', dom.panel, 'living-doc', node.summary);
        element('span', dom.panel, '', node.path ? place2(node) : 'Source: not found in the repository.');
        if (node.path) action('Open source', () => openAt(node));
        action('Close', () => choose(null));
        const list = (title, items, draw) => {
            if (!items.length) return;
            const inside = section(title, items.length);
            items.forEach(item => draw(inside, item));
        };
        const linked = (inside, other, detail) => row(inside, other.name, detail || other.tech || other.kind, () => choose(other.id));
        list('Steps', graph.children(node, 'step'), (inside, step) => row(inside, step.name, step.path ? place2(step) : 'source not found', step.path ? () => openAt(step) : null));
        list('Comes from', graph.edges.filter(e => e.target === node.id && !graph.running(graph.byId.get(e.source))), (inside, e) => linked(inside, graph.byId.get(e.source), e.label));
        list('Leads to', graph.edges.filter(e => e.source === node.id && (!graph.running(node) || SHIPPED.includes(e.label))), (inside, e) => linked(inside, graph.byId.get(e.target), e.label));
        list('Talks with', graph.running(node) ? graph.talks(node) : [], (inside, link) => linked(inside, link.other, (link.out ? '→ ' : '← ') + link.label));
        list('Holds', graph.nodes.filter(n => n.parent === node.id && graph.running(n)), (inside, child) => linked(inside, child));
        const parts = modulesOf(graph, [node]);
        list('Code', parts, (inside, part) => row(inside, part.name, part.path || '', part.path ? () => openAt(part) : null));
        const paths = parts.map(part => part.path).filter(Boolean);
        if (!map || !paths.length) return;
        const members = new Set();
        map.bricks.forEach((brick, index) => {
            const file = map.files[brick.file];
            if (paths.some(path => file === path || file.startsWith(path + '/'))) members.add(index);
        });
        if (!members.size) return;
        about(dom.panel, node.name, partsOf(members));
        card(members, 2);
    }

    function frame() {
        if (!visible || !stage || flat()) return;
        const width = dom.canvas.clientWidth, height = dom.canvas.clientHeight;
        if (width && height && (stage.size[0] !== width || stage.size[1] !== height)) {
            // The room changed its shape (a side panel was dragged or folded, the window resized). The camera stands
            // as much farther or nearer as a fitted picture would: what filled the room still fills it, and what the
            // person zoomed into stays as large.
            if (stage.size[0] && view) {
                const target = stage.controls.target, form = A.living.form;
                const step = form.reach(stage.camera, width / height) / form.reach(stage.camera, stage.size[0] / stage.size[1]);
                stage.camera.position.sub(target).multiplyScalar(step).add(target);
            }
            stage.size = [width, height];
            stage.renderer.setSize(width, height);
            stage.camera.aspect = width / height;
            stage.camera.updateProjectionMatrix();
            stale = true;
        }
        const moved = stage.controls.update();
        const now = performance.now();
        const moving = formShown() && A.living.form.frame(now);
        // A still picture is not drawn again; what only travels along the lines is drawn thirty times a second.
        if (!moved && !stale && !(moving && now - lastDrawn > 32)) return;
        lastDrawn = now;
        stage.renderer.render(stage.scene, stage.camera);
        const place3 = moved || stale || Boolean(view && A.living.kit.scenario());
        stale = false;
        if (!view || !place3) return;
        const taken = [], point = new stage.T.Vector3();
        view.labels.forEach(({ node, at }) => {
            point.copy(at).project(stage.camera);
            if (point.z > 1) { node.style.display = 'none'; return; }
            node.style.display = '';
            const x = (point.x + 1) / 2 * width;
            let y = (1 - point.y) / 2 * height;
            // Measured once: asking the page for a size on every frame makes it lay itself out again each time.
            let size = boxes.get(node);
            if (!size) { size = [node.offsetWidth + 6, node.offsetHeight + 2]; boxes.set(node, size); }
            const [w, h] = size;
            for (let attempt = 0; attempt < 20; attempt++) {
                const other = taken.find(o => Math.abs(o.x - x) < (o.w + w) / 2 && Math.abs(o.y - y) < (o.h + h) / 2);
                if (!other) break;
                const side = y < other.y ? -1 : 1;
                y = other.y + side * (other.h + h) / 2 + side;
            }
            taken.push({ x, y, w, h });
            node.style.left = x + 'px';
            node.style.top = y + 'px';
        });
    }

    function start() {
        visible = true;
        stage.renderer.setAnimationLoop(frame);
    }

    function show(projectRoot) {
        if (!mount()) return;
        // Called on every payload update while an analysis runs: draw again only what has changed.
        const again = !visible;
        dom.host.hidden = false;
        dom.host.parentElement.classList.add('living-mode');
        if (projectRoot !== root) {
            root = projectRoot; map = null; focus = []; view = null; picked = null; drawn = ''; failed = false;
            A.living.panels.load(root);
            Object.values(off).forEach(set => set.clear()); sources.clear();
            clearScene(); dom.labels.textContent = ''; dom.sheet.textContent = '';
        }
        loadThree().then(T => {
            if (dom.host.hidden) return;
            if (!stage) stage = createStage(T);
            start();
            if (flat()) { if (drawn !== sheetKey()) rebuild(!drawn); }
            else if (map && !view) rebuild(true);
            // A Development session may have started or ended while another view was open.
            if (A.living.tools) A.living.tools.developmentChanged();
            if (!map && !loading && (again || !failed)) refresh();
        }).catch(error => say(error.message));
    }

    function refresh() {
        if (!mount()) return;
        loading = true;
        failed = false;
        say('Reading the code…');
        A.post('livingBuild', {});
    }

    function hide() {
        visible = false;
        if (stage) stage.renderer.setAnimationLoop(null);
        if (dom) { dom.host.hidden = true; dom.host.parentElement.classList.remove('living-mode'); }
    }

    window['setLivingFound'] = function (projectRoot, payload) {
        if (payload.explain) {
            explained.set(payload.explain, payload);
            if (visible) renderChrome(); else A.renderDetails();
            return;
        }
        if (!dom || !map || projectRoot !== root || cleared) return;
        asking = '';
        found = null;
        if (payload.found) {
            const hits = new Map(payload.found.hits.map(hit => [hit.brick, hit]));
            found = { query: payload.query, note: payload.note, terms: payload.found.terms, hits,
                      rating: payload.rating, ratings: payload.ratings, ratingError: payload.ratingError,
                      mass: payload.found.hits.reduce((sum, hit) => sum + hit.weight, 0), measured: new WeakMap() };
        }
        rebuild(false);
        if (payload.error) { dom.panel.hidden = false; dom.panel.textContent = ''; element('b', dom.panel, '', payload.error); }
    };

    window['setLivingMap'] = function (projectRoot, payload) {
        if (!mount() || (root !== null && projectRoot !== root)) return;
        root = projectRoot;
        loading = false;
        found = null;
        picked = picked && picked.node ? picked : null;
        failed = Boolean(payload.error);
        if (failed) { map = null; view = null; clearScene(); dom.labels.textContent = ''; say(payload.error); return; }
        map = payload.map;
        focus = [];
        sources.clear();
        if (A.living.tools) A.living.tools.mapped(map);
        rebuild(!flat() || !drawn);
    };

    /** Draws again what a tool lights or says. */
    function redraw() {
        renderChrome();
        if (view) { drawBlocks(); paint(); }
    }

    /** The system of the code map that stands for an application. */
    const systemIndex = name => map ? map.systems.findIndex(system => system.name === name) : -1;
    function openSystem(name) {
        const index = systemIndex(name);
        if (index >= 0) { mode = FORM; dive([index]); }
    }

    A.living = { show, hide, refresh, about, openSystem, hasSystem: name => systemIndex(name) >= 0, fit: () => rebuild(true), redraw, select, gotSource, root: () => root };

    /** What the living form reads and asks of this view. */
    A.living.kit = {
        map: () => map, view: () => view, dom: () => dom, picked: () => picked, hovered: () => over, depth: () => focus.length,
        channels: CHANNELS, visible: kept, channelOn, hiddenEnds: () => off.ends, pick: choosePart, open, source,
        security: () => Boolean(A.living.tools && A.living.tools.security()),
        relevance, strength, named, badge,
        invalidate: () => { stale = true; }, about,
        scenario: () => A.living.tools ? A.living.tools.scenario() : null,
    };
})();
