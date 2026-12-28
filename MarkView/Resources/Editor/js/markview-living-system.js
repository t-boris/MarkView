/* Living map, the applications: what the repository is made of, what each program runs against and how they reach each
 * other. Data: SystemMap (Core), sent with the architecture payload. Every line rests on a line of a file, and the way
 * down leads into the application's own code. */
(function () {
    'use strict';
    const A = window['MVArchitecture'] || (window['MVArchitecture'] = {});
    if (!A.ready || !A.living) return;

    const PEOPLE = ['web', 'desktop', 'mobile', 'cli'];
    const VERBS = { calls: ['calls', 'is called by'], commands: ['sends commands to', 'takes commands from'],
        events: ['sends events to', 'receives events from'], data: ['writes what is read by', 'reads what is written by'],
        starts: ['starts', 'is started by'], uses: ['uses', 'is used by'] };
    const NS = 'http://www.w3.org/2000/svg';

    const element = (tag, parent, cls, text) => {
        const node = document.createElement(tag);
        if (cls) node.className = cls;
        if (text !== undefined) node.textContent = text;
        if (parent) parent.appendChild(node);
        return node;
    };
    const data = () => A.ui && A.ui.payload && A.ui.payload.system || null;
    let picked = null, cards = new Map(), drawing = null, lines = [];
    const plural = (n, word) => n + ' ' + word + (n === 1 ? '' : 's');

    /** Services an application reaches, and those only the deployment files declare. */
    function split(map) {
        const used = new Set(map.links.map(link => link.to));
        return { used: map.services.filter(s => used.has(s.name)), declared: map.services.filter(s => !used.has(s.name)) };
    }

    /** A message broker many applications share is drawn as a bar they all attach to. */
    function brokers(map, used) {
        return used.filter(service => service.kind === 'queue' && new Set(map.links.filter(l => l.to === service.name).map(l => l.from)).size > 2);
    }

    function card(parent, name, kind, detail, cls) {
        const node = element('div', parent, 'living-card system ' + cls);
        node.dataset.node = name;
        element('i', node, '', kind);
        element('b', node, '', name);
        if (detail) element('span', node, '', detail);
        node.addEventListener('click', () => choose(picked === name ? null : name));
        cards.set(name, node);
        return node;
    }

    function column(parent, title, cls) {
        const node = element('div', parent, 'living-column system ' + (cls || ''));
        element('h4', node, '', title);
        return node;
    }

    function draw(sheet) {
        cards = new Map();
        lines = [];
        const map = data();
        if (!map || !map.applications.length) {
            const busy = Boolean(A.ui && A.ui.payload && A.ui.payload.busy);
            const empty = element('div', sheet, 'living-empty');
            element('p', empty, '', busy ? 'The assistant is reading the repository. Applications appear here as soon as they are found.'
                : 'The applications and services of this project are not mapped yet.');
            const run = element('button', empty, '', busy ? 'Analysis is running…' : 'Run analysis');
            run.disabled = busy;
            run.addEventListener('click', () => { run.disabled = true; run.textContent = 'Analysis is running…'; A.post('analyze'); });
            return;
        }
        const { used, declared } = split(map);
        const bars = brokers(map, used);
        // Pairs that only share stored data are counted apart: neither program asks the other for anything.
        const between = map.links.filter(l => map.applications.some(a => a.name === l.to));
        const pair = l => [l.from, l.to].sort().join('|');
        const pairs = new Set(between.filter(l => l.kind !== 'data').map(pair));
        const shared = new Set(between.map(pair).filter(key => !pairs.has(key)));
        element('h3', sheet, 'living-count', plural(map.applications.length, 'application') + ' · ' + plural(used.length, 'service') + ' in use · '
            + plural(pairs.size, 'connected pair')
            + (shared.size ? ' · ' + shared.size + ' more only share data' : '')
            + (map.complete ? '' : ' · links are still being read'));
        const board = element('div', sheet, 'living-system');
        drawing = document.createElementNS(NS, 'svg');
        board.appendChild(drawing);
        const heads = drawing.appendChild(document.createElementNS(NS, 'defs'));
        Object.keys(VERBS).forEach(kind => {
            const marker = heads.appendChild(document.createElementNS(NS, 'marker'));
            Object.entries({ id: 'living-head-' + kind, viewBox: '0 0 8 8', refX: 8, refY: 4, markerWidth: 8, markerHeight: 8,
                markerUnits: 'userSpaceOnUse', orient: 'auto', class: kind }).forEach(([key, value]) => marker.setAttribute(key, String(value)));
            marker.appendChild(document.createElementNS(NS, 'path')).setAttribute('d', 'M0 0 L8 4 L0 8 Z');
        });
        const degree = name => map.links.filter(l => l.from === name || l.to === name).length;
        const apps = map.applications.slice().sort((a, b) => degree(b.name) - degree(a.name) || a.name.localeCompare(b.name));
        // A program another application starts is a part of the way behind it, whatever its kind.
        const used_ = a => PEOPLE.includes(a.kind) && !map.links.some(l => l.to === a.name && l.kind === 'starts');
        const front = apps.filter(used_), back = apps.filter(a => !used_(a));
        const columns = (list, title) => {
            if (!list.length) return;
            // A long list stands in two columns, so the picture stays about as wide as it is high.
            const per = list.length > 9 ? Math.ceil(list.length / 2) : list.length;
            for (let i = 0; i < list.length; i += per) {
                const node = column(board, i ? '\u00a0' : title, 'apps');
                list.slice(i, i + per).forEach(app => card(node, app.name, app.kind + (app.tech ? ' · ' + app.tech : ''), '', 'app'));
            }
        };
        columns(front, 'Applications people use');
        columns(back, 'Applications behind them');
        bars.forEach(broker => {
            const node = column(board, 'Messaging', 'bus');
            card(node, broker.name, 'broker', plural(new Set(map.links.filter(l => l.to === broker.name).map(l => l.from)).size, 'application'), 'broker');
        });
        const rest = used.filter(service => !bars.includes(service));
        const data_ = rest.filter(s => ['database', 'cache', 'storage', 'search', 'queue'].includes(s.kind));
        const outside = rest.filter(s => !data_.includes(s));
        [[data_, 'Data'], [outside, 'Platforms and outside services']].forEach(([list, title]) => {
            if (!list.length) return;
            const per = list.length > 14 ? Math.ceil(list.length / 2) : list.length;
            for (let i = 0; i < list.length; i += per) {
                const node = column(board, i ? '\u00a0' : title, 'services');
                list.slice(i, i + per).forEach(service => card(node, service.name, service.kind, '', 'service ' + service.kind));
            }
        });
        if (declared.length) {
            element('h3', sheet, '', 'Declared, but no application was seen to use it');
            const list = element('div', sheet, 'living-rest');
            declared.forEach(service => card(list, service.name, service.kind, '', 'service declared'));
        }
        connect(map, board, bars);
        light(map);
    }

    /** Offsets are not changed by the board's zoom, so the lines are laid once. */
    function place(node, board) {
        let x = 0, y = 0;
        for (let at = node; at && at !== board; at = at.offsetParent) { x += at.offsetLeft; y += at.offsetTop; }
        return { left: x, right: x + node.offsetWidth, x: x + node.offsetWidth / 2, y: y + node.offsetHeight / 2, top: y, height: node.offsetHeight };
    }

    function connect(map, board, bars) {
        drawing.setAttribute('width', board.offsetWidth);
        drawing.setAttribute('height', board.offsetHeight);
        const busNames = new Set(bars.map(b => b.name));
        // The broker stands as high as the picture, so each application reaches it straight across.
        bars.forEach(broker => { cards.get(broker.name).style.height = Math.max(120, board.offsetHeight - 40) + 'px'; });
        const drawn = new Set();
        map.links.forEach(link => {
            const from = cards.get(link.from), to = cards.get(link.to);
            const key = link.from + '|' + link.to + '|' + link.kind;
            if (!from || !to || drawn.has(key)) return;
            drawn.add(key);
            const a = place(from, board), b = place(to, board);
            let d;
            if (busNames.has(link.to)) {
                const start = a.right < b.left ? a.right : a.left, end = a.right < b.left ? b.left : b.right;
                d = 'M' + start + ' ' + a.y + ' L' + end + ' ' + a.y;
            } else if (Math.abs(a.left - b.left) < 4) {
                const bulge = a.left - Math.min(70, 20 + Math.abs(a.y - b.y) / 6);
                d = 'M' + a.left + ' ' + a.y + ' C' + bulge + ' ' + a.y + ' ' + bulge + ' ' + b.y + ' ' + b.left + ' ' + b.y;
            } else {
                const start = a.x < b.x ? a.right : a.left, end = a.x < b.x ? b.left : b.right, half = (start + end) / 2;
                d = 'M' + start + ' ' + a.y + ' C' + half + ' ' + a.y + ' ' + half + ' ' + b.y + ' ' + end + ' ' + b.y;
            }
            const path = document.createElementNS(NS, 'path');
            path.setAttribute('d', d);
            path.setAttribute('class', link.kind);
            path.setAttribute('marker-end', 'url(#living-head-' + link.kind + ')');
            const title = document.createElementNS(NS, 'title');
            title.textContent = link.from + ' ' + (VERBS[link.kind] || VERBS.uses)[0] + ' ' + link.to
                + (link.addresses.length ? '\n' + link.addresses.slice(0, 8).join('\n') : '');
            path.appendChild(title);
            path.addEventListener('click', () => choose(link.from));
            drawing.appendChild(path);
            // Messages and shared data between two applications go through the broker or a store: drawn for the chosen one.
            const between = map.applications.some(app => app.name === link.to);
            lines.push({ path, link, quiet: between && ['events', 'commands', 'data'].includes(link.kind) });
        });
    }

    function light(map) {
        const near = new Set(picked ? [picked] : []);
        lines.forEach(({ path, link, quiet }) => {
            const mine = picked && (link.from === picked || link.to === picked);
            if (mine) { near.add(link.from); near.add(link.to); }
            path.style.display = quiet && !mine ? 'none' : '';
            path.classList.toggle('lit', Boolean(mine));
            path.classList.toggle('dim', Boolean(picked) && !mine);
        });
        cards.forEach((node, name) => {
            node.classList.toggle('on', name === picked);
            node.classList.toggle('dim', Boolean(picked) && !near.has(name));
        });
    }

    function choose(name) {
        picked = name;
        light(data());
        A.living.redraw();
    }

    const open = citation => A.post('openFile', { path: citation.path, line: citation.line, endLine: citation.line });

    function source(parent, citation) {
        const node = element('small', parent, 'living-source', citation.path + ':' + citation.line);
        node.title = citation.quote;
        node.addEventListener('click', event => { event.stopPropagation(); open(citation); });
    }

    function panel(host) {
        const map = data();
        if (!map) { element('b', host, '', 'Applications'); return; }
        const app = map.applications.find(a => a.name === picked), service = map.services.find(s => s.name === picked);
        if (!app && !service) {
            picked = null;
            element('b', host, '', 'Applications and services');
            element('span', host, '', 'Click a box to see what it reaches and the lines of code that show it. Lines between applications that '
                + 'talk through a broker or share data appear for the chosen one.');
            if (map.unaccounted && map.unaccounted.length) {
                element('span', host, 'living-missing', 'Build declarations the map does not account for:');
                map.unaccounted.forEach(path => element('small', host, '', path));
            }
            return;
        }
        element('b', host, '', picked);
        element('span', host, '', app ? app.kind + (app.tech ? ' · ' + app.tech : '')
            : [service.kind, service.product, service.host ? 'provided by ' + service.host : ''].filter(Boolean).join(' · '));
        if (service && service.hostEvidence) source(host, service.hostEvidence);
        const summary = app ? app.summary : service.summary;
        if (summary) element('p', host, 'living-doc', summary);
        if ((app || service).evidence) source(host, (app || service).evidence);
        if (app && A.living.hasSystem(app.name)) {
            element('button', host, '', 'Open its code').addEventListener('click', () => A.living.openSystem(app.name));
        }
        const groups = new Map();
        map.links.forEach(link => {
            const out = link.from === picked;
            if (!out && link.to !== picked) return;
            const title = (VERBS[link.kind] || VERBS.uses)[out ? 0 : 1];
            if (!groups.has(title)) groups.set(title, []);
            groups.get(title).push({ other: out ? link.to : link.from, link });
        });
        groups.forEach((items, title) => {
            element('h4', host, '', title);
            items.forEach(({ other, link }) => {
                const row = element('div', host, 'living-reach');
                element('em', row, '', other).addEventListener('click', () => choose(other));
                if (link.addresses.length) element('span', row, '', link.addresses.slice(0, 12).join(', ')
                    + (link.addresses.length > 12 ? ' and ' + (link.addresses.length - 12) + ' more' : ''));
                link.evidence.slice(0, 3).forEach(citation => source(row, citation));
            });
        });
        if (!groups.size) element('span', host, '', 'No link to it or from it was found.');
    }

    A.living.system = { draw, panel, key: () => JSON.stringify([data(), Boolean(A.ui && A.ui.payload && A.ui.payload.busy)]),
        clear: () => { picked = null; } };
})();
