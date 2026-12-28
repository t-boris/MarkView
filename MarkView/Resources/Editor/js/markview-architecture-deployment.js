        // X-Ray tab: the Deployment view, drawn from the deployment model the Deployment scene of the Living map draws
        // from as well (markview-deployment-model.js), so the two say the same. A place is a box and what stands on it
        // is inside. Columns from left to right, named as the zones of the scene: where it is built (the builders with
        // their steps), the packages, where they are kept, where it runs, the outside world, and what is there for
        // development and tests only. Everything is placed by hand, so the picture is the same on every redraw and no
        // box covers another. A selected box has a card of its own.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const { addRow, appendText, kindLabel, linkButton, post, ui } = A;
            Object.assign(A, { deploymentDrawing, deploymentHeadings, deploymentLayout, deploymentNode, renderDeploymentCard });

            const titles = ['Built on', 'Packages', 'Kept in', 'Runs on', 'Outside world', 'Development and tests'];
            const columnOfZone = { build: 0, shelf: 2, run: 3, lab: 5 };
            /** The kind a thing of the model is drawn as. An application and a service keep their own. */
            const drawnKind = { builder: 'job', tool: 'external', crate: 'artifact', outside: 'external' };

            /** The stored view, the maps it was read with and what was drawn from them. */
            let drawing = { stored: null, system: null, living: null, view: null };

            /** What the tab draws: the deployment model as a view of boxes in boxes. A thing the stored view has keeps
             *  its id, so its card, its rating and a focus on it find the same thing. */
            function deploymentDrawing(stored) {
                const system = ui.payload.system || null;
                const living = A.living ? A.living.codeMap(ui.payload.root) : null;
                if (drawing.stored === stored && drawing.system === system && drawing.living === living) return drawing.view;
                const M = A.deploymentModel, model = M.read(stored, system, living);
                const root = stored.nodes.find(function(n) { return n.kind === 'root'; });
                const top = root ? root.id : undefined;
                const nodes = root ? [root] : [];
                const notes = function(list) { return list.filter(Boolean).join(' · '); };
                model.sites.forEach(function(site) {
                    const note = site.zone === 'lab' ? M.STAGE[site.stage] : site.provider ? 'provides what stands here'
                        : site.reached || !site.stated ? '' : 'nothing deploys here';
                    nodes.push(Object.assign({}, site.node, { id: site.id, parent: top, kind: site.client ? 'device' : 'infra', name: site.name,
                        tech: notes([site.sub, note]), summary: site.summary, path: site.path, line: site.line, column: columnOfZone[site.zone] }));
                    site.items.forEach(function(item) {
                        nodes.push(Object.assign({}, item.node, { id: item.id, parent: site.id, kind: drawnKind[item.kind] || item.node.kind, name: item.name,
                            tech: notes([item.tech, item.stage && item.stage !== site.stage ? M.STAGE[item.stage] : '', item.starter ? 'started by ' + item.starter : '']),
                            summary: item.summary, path: item.path, line: item.line }));
                        item.steps.forEach(function(step) { nodes.push(step); });
                    });
                });
                model.packs.forEach(function(pack) { nodes.push(Object.assign({}, pack.node, { parent: top, column: 1 })); });
                model.outside.forEach(function(one) { nodes.push(Object.assign({}, one.node, { parent: top, tech: one.tech, column: 4 })); });
                const drawn = new Set(nodes.map(function(n) { return n.id; }));
                stored.nodes.forEach(function(n) { if (n.kind === 'moduleRef' && drawn.has(n.parent)) nodes.push(n); });
                const edges = [];
                const link = function(source, target, label) {
                    if (drawn.has(source) && drawn.has(target) && source !== target) edges.push({ source: source, target: target, label: label });
                };
                model.builds.forEach(function(pair) { link(pair[0], pair[1], 'produces'); });
                model.ships.forEach(function(ship) { link(ship.pack || ship.maker, ship.item || ship.to, ship.verb); });
                model.wires.forEach(function(wire) { link(wire.from, wire.to, wire.label); });
                drawing = { stored: stored, system: system, living: living, view: Object.assign({}, stored, { nodes: nodes, edges: edges }) };
                return drawing.view;
            }
            const colors = { job: '#6c8cff', artifact: '#d9822b', datastore: '#8a94a6', queue: '#8a94a6', external: '#4aa3c4', step: '' };
            const width = 250;         // every leaf box
            const pad = 14;            // matches the box padding of the stylesheet
            const rowGap = 24;
            const subGap = 36;         // between the parts of a column that was too tall
            const columnGap = 110;     // room for an edge label
            const headingRoom = 44;

            function textRows(text, perChar, room) {
                return String(text).split('\n').reduce(function(sum, line) {
                    return sum + Math.max(1, Math.ceil(line.length * perChar / room));
                }, 0);
            }

            /** The box of one node: its short text and size. A summary is read in the card, not on the picture. */
            function deploymentNode(node, element, scene) {
                const data = element.data;
                const box = element.classes.split(' ').includes('box');
                const step = node.kind === 'step';
                let label = step ? String(node.id.split('#').pop()) + '. ' + node.name
                    : [node.name, node.tech].filter(Boolean).join('\n');
                if (label.length > 110) label = label.slice(0, 108) + '…';
                const own = step ? width : width + pad * 2;
                const w = node.parent && scene.drawnIds.has(node.parent) ? width : own;
                const rows = textRows(label, step ? 6.1 : 6.4, w - 20);
                Object.assign(data, { label: label, w: w, tw: w - 16, h: Math.max(30, 12 + rows * 14), expandable: 0,
                    column: node.column, fill: data.dimmed ? data.fill : colors[node.kind] ?? '#2fa37a' });
                element.classes = [node.kind, box ? 'box' : 'leaf'].join(' ');
                return element;
            }

            /** A caption over every column that has boxes. */
            function deploymentHeadings(drawn) {
                const ids = new Set(drawn.map(function(n) { return n.id; }));
                const used = new Set(drawn.filter(function(n) { return !ids.has(n.parent); }).map(function(n) { return n.column; }));
                return Array.from(used).sort().map(function(column) {
                    return { group: 'nodes', data: { id: 'heading:' + column, label: titles[column], kind: 'heading', column: column,
                        w: width, tw: width, h: 20, fill: '', dimmed: 0, provisional: 0, flag: 0, expandable: 0 },
                        classes: 'heading leaf' };
                });
            }

            /** How much room a box takes with everything in it. */
            function measure(node) {
                const kids = node.children();
                if (!kids.length) return { node: node, w: node.data('w'), h: node.data('h'), kids: [] };
                const inner = kids.toArray().map(measure);
                const w = Math.max.apply(null, inner.map(function(k) { return k.w; })) + pad * 2;
                const title = textRows(node.data('label'), 6.6, w) * 14 + 6;
                const h = title + pad * 2 + inner.reduce(function(sum, k) { return sum + k.h; }, 0) + 8 * (inner.length - 1);
                return { node: node, w: w, h: h, title: title, kids: inner };
            }

            function placeBlock(block, left, top) {
                if (!block.kids.length) {
                    block.node.position({ x: left + block.w / 2, y: top + block.h / 2 });
                    return;
                }
                let y = top + block.title + pad;
                block.kids.forEach(function(kid) {
                    placeBlock(kid, left + (block.w - kid.w) / 2, y);
                    y += kid.h + 8;
                });
            }

            /** The columns in reading order. Places whose builders produce something come first; every later column
             *  follows the order of what links to it, so links cross as little as they can. */
            function columns() {
                const tops = A.cy.nodes().orphans().filter(function(n) { return n.data('kind') !== 'heading'; }).toArray();
                const links = A.cy.edges().toArray().map(function(e) {
                    const top = function(n) { return n.ancestors().length ? n.ancestors().last().id() : n.id(); };
                    return [top(e.source()), top(e.target())];
                });
                const rank = new Map();
                return titles.map(function(_, column) {
                    const items = tops.filter(function(n) { return n.data('column') === column; });
                    const weight = new Map(items.map(function(n) {
                        const id = n.id();
                        if (!column) return [id, links.some(function(l) { return l[0] === id; }) ? 0 : 1];
                        const near = links.filter(function(l) { return l[0] === id || l[1] === id; })
                            .map(function(l) { return rank.get(l[0] === id ? l[1] : l[0]); })
                            .filter(function(r) { return r !== undefined; });
                        return [id, near.length ? near.reduce(function(a, b) { return a + b; }, 0) / near.length : Infinity];
                    }));
                    items.sort(function(a, b) { return weight.get(a.id()) - weight.get(b.id()) || 0; });
                    items.forEach(function(n, i) { rank.set(n.id(), i); });
                    return { column: column, blocks: items.map(measure) };
                }).filter(function(c) { return c.blocks.length; });
            }

            /** Each column cut into parts no taller than `limit` (a single taller box stands alone). */
            function pack(list, limit) {
                let total = 0, height = 0;
                const packed = list.map(function(c) {
                    const parts = [];
                    c.blocks.forEach(function(block) {
                        const last = parts[parts.length - 1];
                        if (last && last.h + rowGap + block.h <= limit) { last.blocks.push(block); last.h += rowGap + block.h; }
                        else parts.push({ blocks: [block], h: block.h });
                    });
                    parts.forEach(function(p) {
                        p.w = Math.max.apply(null, p.blocks.map(function(b) { return b.w; }));
                        height = Math.max(height, p.h);
                    });
                    const w = parts.reduce(function(sum, p) { return sum + p.w; }, subGap * (parts.length - 1));
                    total += w;
                    return { column: c.column, parts: parts, w: w };
                });
                return { columns: packed, w: total + columnGap * (packed.length - 1), h: height + headingRoom };
            }

            /** The packing that can be shown largest; columns stay whole unless cutting them gains a lot. */
            function bestPacking(list, canvas) {
                const scale = function(p) { return Math.min((canvas.w - 48) / p.w, (canvas.h - 48) / p.h, 1.3); };
                const whole = pack(list, Infinity);
                let best = whole;
                list.forEach(function(c) {
                    let sum = -rowGap;
                    c.blocks.forEach(function(block) {
                        sum += rowGap + block.h;
                        const trial = pack(list, sum);
                        if (scale(trial) > scale(best)) best = trial;
                    });
                });
                return scale(best) > scale(whole) * 1.15 ? best : whole;
            }

            function deploymentLayout(keepView, fitTo) {
                const canvas = { w: Math.max(200, A.cy.width()), h: Math.max(200, A.cy.height()) };
                const list = columns();
                if (!list.length) return;
                const packing = bestPacking(list, canvas);
                // The window's width that is left over goes between the columns, its height between the boxes.
                const spare = packing.h * canvas.w / canvas.h - packing.w;
                const gap = columnGap + Math.max(0, Math.min(130, spare / Math.max(1, packing.columns.length - 1)));
                const height = Math.max(packing.h, Math.min(packing.h * 1.6, (packing.w * canvas.h) / canvas.w));
                let x = 0;
                A.cy.batch(function() {
                    packing.columns.forEach(function(c) {
                        // A cut column of builders has the ones that produce something (listed first) next to what they produce.
                        const parts = c.column === 0 ? c.parts.slice().reverse() : c.parts;
                        const heading = A.cy.getElementById('heading:' + c.column);
                        heading.position({ x: x + c.w / 2, y: 10 });
                        parts.forEach(function(part) {
                            const free = height - headingRoom - part.h;
                            const between = rowGap + Math.min(36, Math.max(0, free) / Math.max(1, part.blocks.length));
                            let y = headingRoom;
                            part.blocks.forEach(function(block) {
                                placeBlock(block, x + (part.w - block.w) / 2, y);
                                y += block.h + between;
                            });
                            x += part.w + subGap;
                        });
                        x += gap - subGap;
                    });
                    routeWithinColumns();
                });
                frame(keepView, fitTo);
            }

            /** A straight line between two boxes of one column runs through the boxes between them: it goes around. */
            function routeWithinColumns() {
                A.cy.edges().forEach(function(e) {
                    const from = e.source().position(), to = e.target().position();
                    if (Math.abs(from.x - to.x) > width / 2) { e.removeData('arc side'); return; }
                    const reach = 40 + Math.abs(to.y - from.y) * 0.15;
                    e.data({ arc: from.y < to.y ? -reach : reach, side: 'right' });
                });
            }

            function frame(keepView, fitTo) {
                const target = fitTo ? A.cy.getElementById(fitTo) : null;
                if (target && target.length) A.cy.fit(target.union(target.descendants()).union(target.neighborhood()), 40);
                else if (!keepView) A.cy.fit(A.cy.elements(), 24);
                else return;
                if (A.cy.zoom() > 1.3) { A.cy.zoom(1.3); A.cy.center(); }
            }

            // ---------------------------------------------------------------- the card of a selected box

            function sourceLink(d, node) {
                if (!node.path) return;
                d.appendChild(linkButton(node.path + (node.line ? ':' + node.line : ''),
                    function() { post('openFile', { path: node.path, line: node.line }); }, 'arch-path'));
            }

            function boxLink(d, node, text) {
                d.appendChild(linkButton(text || node.name, function() {
                    /** @type {any} */ (window).architectureFocus(node.id, 'deployment');
                }, 'arch-path'));
            }

            /** A headed list of the boxes linked by `edges`, each with the label of its link. */
            function linked(d, heading, edges, end, idx) {
                if (!edges.length) return;
                appendText(d, 'h5', '', heading);
                edges.forEach(function(e) {
                    const other = idx.byId.get(e[end]);
                    if (other) boxLink(d, other, other.name + (e.label && e.label !== 'produces' ? ' · ' + e.label : ''));
                });
            }

            /** The place a thing stands on, when it stands on one. */
            function standsOn(d, node, idx, heading) {
                const place = idx.byId.get(node.parent);
                if (!place || place.kind === 'root') return;
                appendText(d, 'h5', '', heading);
                boxLink(d, place);
            }

            function childrenOf(node, idx, kind) {
                return (idx.children.get(node.id) || []).map(function(id) { return idx.byId.get(id); })
                    .filter(function(n) { return n && (kind ? n.kind === kind : n.kind !== 'moduleRef'); });
            }

            function stepCard(d, node, idx) {
                const job = idx.byId.get(node.parent);
                if (job) {
                    appendText(d, 'h5', '', 'Step ' + node.id.split('#').pop() + ' of ' + childrenOf(job, idx, 'step').length);
                    boxLink(d, job);
                }
                sourceLink(d, node);
                if (!node.path || !node.line) appendText(d, 'p', 'arch-muted', 'No line of the project’s files is known for this step.');
            }

            function jobCard(d, node, view, idx) {
                addRow(d, 'Trigger', node.tech || 'Not known');
                sourceLink(d, node);
                const steps = childrenOf(node, idx, 'step');
                if (steps.length) appendText(d, 'h5', '', 'Steps');
                steps.forEach(function(step, i) {
                    d.appendChild(linkButton((i + 1) + '. ' + step.name, function() {
                        if (step.path) post('openFile', { path: step.path, line: step.line });
                    }, 'arch-path'));
                    if (step.summary) appendText(d, 'p', 'arch-muted', step.summary);
                });
                standsOn(d, node, idx, 'Runs on');
                linked(d, 'Produces', view.edges.filter(function(e) { return e.source === node.id; }), 'target', idx);
            }

            function boxCard(d, node, view, idx) {
                sourceLink(d, node);
                standsOn(d, node, idx, 'Stands on');
                const into = view.edges.filter(function(e) { return e.target === node.id; });
                const out = view.edges.filter(function(e) { return e.source === node.id; });
                const shipped = function(e) { return ['produces', 'published to', 'deployed to'].includes(e.label); };
                linked(d, node.kind === 'artifact' ? 'Built by' : 'Shipped here', into.filter(shipped), 'source', idx);
                linked(d, 'Goes to', out.filter(shipped), 'target', idx);
                linked(d, 'Talks to', out.filter(function(e) { return !shipped(e); }), 'target', idx);
                linked(d, 'Used by', into.filter(function(e) { return !shipped(e); }), 'source', idx);
                const inside = childrenOf(node, idx);
                if (inside.length) appendText(d, 'h5', '', 'Contains');
                inside.forEach(function(child) { boxLink(d, child); });
                const modules = childrenOf(node, idx, 'moduleRef');
                if (modules.length) appendText(d, 'h5', '', 'Code that runs here · ' + modules.length);
                modules.slice(0, 30).forEach(function(module) {
                    if (!module.path) { appendText(d, 'p', '', module.name); return; }
                    d.appendChild(linkButton(module.path, function() { post('openFile', { path: module.path }); }, 'arch-path'));
                });
            }

            const kindNames = { job: 'way of shipping', step: 'command', artifact: 'what is produced' };

            function renderDeploymentCard(d, node, panel) {
                appendText(d, 'h4', '', node.name);
                const badges = document.createElement('div'); badges.className = 'arch-badges';
                [kindNames[node.kind] || kindLabel(node), node.kind === 'job' ? null : node.tech].forEach(function(b) {
                    if (b) appendText(badges, 'span', '', b);
                });
                d.appendChild(badges);
                if (node.summary) appendText(d, 'p', '', node.summary);
                if (node.kind === 'step') stepCard(d, node, panel.idx);
                else if (node.kind === 'job') jobCard(d, node, panel.view, panel.idx);
                else boxCard(d, node, panel.view, panel.idx);
            }
        })(/** @type {any} */ (window).MVArchitecture);
