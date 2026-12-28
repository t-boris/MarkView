        // X-Ray tab: the layered picture of the Code and Logical views, placed box by box.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const { bandRoles, crossRoles, ui } = A;
            Object.assign(A, { layeredBands });

            // Room between bands, where the next band's title sits: two lines (name, then
            // files and lines) of 15 px type, its 6 px margin, and air above it.
            const gap = 58;
            const pad = 14;            // matches the box padding of the stylesheet
            const cellGap = 12;
            // An opened part is drawn this much larger than its closed neighbours (the box wraps its parts'
            // borders), so it is placed this much smaller and the layer's edges stay in line (BUG-085).
            const nest = 2.5;
            const colGap = 24;
            // A column with many parts grows sideways, up to this many parts per row.
            const columnGridLimit = 4;

            /** Code layers and role-labelled Logical components follow their architectural roles.
             *  Logical support components stack beside the flow. Code uses full-width bands for the layers of the
             *  flow, stacked in order, with the cross-cutting layers as columns running down
             *  beside them; Users sit above the stack and the external dependencies below it.
             *  Every box is placed by hand so the picture stays the same between redraws. */
            function layeredBands(keepView, fitTo) {
                const groups = bandGroups();
                if (!groups) return false;
                sizeUnit = meanArea();
                // While the width of the bands is chosen, opened parts count as closed: opening a part must not
                // change the columns the closed parts stand in, only make its layer taller.
                const pass = { logical: ui.view === 'logical', closedOnly: false };
                const bandWidth = chooseBandWidth(pass, groups);
                const placed = place(pass, groups, bandWidth);
                const fullWidth = bandWidth + placed.cross;
                placeActors(fullWidth);
                placeExternal(pass, { bandWidth: bandWidth, fullWidth: fullWidth, top: placed.height + gap });
                if (pass.logical) routeAround(bandWidth / 2);
                frameBands(keepView, fitTo);
                return true;
            }

            /** The bands of the flow and the cross-cutting columns, or null when this graph is not drawn in layers. */
            function bandGroups() {
                const logical = ui.view === 'logical';
                const roots = A.cy.nodes().orphans();
                // An opened box of the Code view is laid out by the same rules, on its own.
                if (ui.drill[ui.view]) return !logical && roots.length ? { bands: roots.toArray(), columns: [], standalone: [] } : null;
                if (!logical) {
                    const layers = roots.filter(n => n.data('kind') === 'layer');
                    const standalone = roots.filter(n => n.data('kind') === 'component').toArray();
                    if (!layers.length) return null;
                    if (roots.some(n => !['layer', 'component', 'actors', 'externalGroup'].includes(n.data('kind')))) return null;
                    const primaryFlow = bandRoles.filter(r => r !== 'other');
                    const bands = byRole(layers, primaryFlow);
                    const columns = byRole(layers, crossRoles);
                    const otherBands = byRole(layers, ['other']);
                    const known = new Set(bands.concat(columns, otherBands).map(function(n) { return n.id(); }));
                    layers.forEach(function(n) { if (!known.has(n.id())) bands.push(n); });
                    otherBands.forEach(function(n) { bands.push(n); });
                    return (bands.length || columns.length) ? { bands: bands, columns: columns, standalone: standalone } : null;
                }
                const tops = roots.filter(n => n.data('kind') === 'layer' || n.data('kind') === 'component');
                if (A.overviewClipped || needsDependencyLayout(roots, tops)) return null;
                if (!tops.length) return null;
                const roles = layerRoles(true);
                const bands = byRole(tops, roles.flow);
                const columns = byRole(tops, roles.across);
                if (!bands.length && !tops.some(n => n.data('kind') === 'layer')) return null;
                const known = new Set(bands.concat(columns).map(function(n) { return n.id(); }));
                tops.forEach(function(n) { if (!known.has(n.id())) bands.push(n); });
                return bands.length ? { bands: bands, columns: columns, standalone: [] } : null;
            }

            /** The roles stacked along the flow, and the roles that run across it. */
            function layerRoles(logical) {
                if (!logical) return { flow: bandRoles, across: crossRoles };
                return { flow: ['presentation', 'ui', 'api', 'application', 'domain', 'integration', 'data'],
                         across: ['docs', 'tooling', 'tests', 'config', 'platform', 'shared', 'infra', 'infrastructure'] };
            }

            /** Keep the dependency layout for large maps, proportional sizes and mixed top-level nodes. */
            function needsDependencyLayout(roots, tops) {
                // Applications are peers that call each other, not layers stacked along a flow: they are laid out by
                // their links.
                return ui.overlay === 'size' || tops.length > 20 || A.cy.nodes().length > 150 ||
                    tops.some(n => n.id().startsWith('behavior:app:')) ||
                    roots.length !== tops.length + roots.filter('[kind = "externalGroup"]').length;
            }

            function byRole(tops, roles) {
                return roles.map(function(r) { return tops.filter(function(n) { return n.data('role') === r; }).toArray(); })
                    .reduce(function(a, b) { return a.concat(b); }, []);
            }

            /** Lay out once to learn how tall the diagram is, then choose a width that fills the
             *  canvas instead of leaving the diagram a wide strip across an empty window. */
            function chooseBandWidth(pass, groups) {
                const bandWidth = Math.max(560, Math.min(1120, groups.columns.length ? 860 : 1000));
                pass.closedOnly = true;
                const first = place(pass, groups, bandWidth);
                const ratio = Math.max(0.6, A.cy.width() / Math.max(1, A.cy.height()));
                const wanted = Math.round(Math.max(520, Math.min(1600, ratio * first.height - first.cross)));
                pass.closedOnly = false;
                return Math.abs(wanted - bandWidth) > 40 ? wanted : bandWidth;
            }

            /** One pass over the stack with the given band width: the stack's height, the
             *  diagram's height (a column that still cannot fit may be taller) and the width
             *  the cross-cutting columns take beside the stack. */
            function place(pass, groups, bandWidth) {
                let y = 0;
                groups.bands.forEach(function(band) { y += fill(pass, band, { left: 0, top: y, width: bandWidth, minHeight: 0 }) + gap; });
                const stack = { width: bandWidth, height: Math.max(1, y - gap) };
                if (pass.logical && groups.columns.length) return placeSideStack(pass, groups.columns, stack);
                const placed = placeColumns(pass, groups.columns, stack);
                // A short stack may have fewer bands than the side grid has rows.
                // Distribute the excess across closed bands, preserving cell widths.
                if (!pass.closedOnly && groups.bands.length && placed.height > stack.height && !holdsOpened(pass, A.cy.nodes().orphans().children())) {
                    const extra = (placed.height - stack.height) / groups.bands.length;
                    let top = 0;
                    for (const band of groups.bands) {
                        const box = { left: 0, top, width: bandWidth, minHeight: 0 };
                        box.minHeight = fill(pass, band, box) + extra;
                        top += fill(pass, band, box) + gap;
                    }
                }
                const standalone = groups.standalone || [];
                if (standalone.length) {
                    const totalWidth = bandWidth + placed.cross;
                    const standaloneTop = placed.height + gap;
                    const standaloneHeight = placeStandalone(pass, standalone, { left: 0, top: standaloneTop, width: totalWidth });
                    return { height: standaloneTop + standaloneHeight, cross: placed.cross };
                }
                return placed;
            }

            /** Places standalone root Code components (e.g. unlayered or previous-analysis components) below the stacked layers
             *  without breaking the architectural band layout. */
            function placeStandalone(pass, standalone, box) {
                if (holdsOpened(pass, standalone)) {
                    return fillOpened(pass, standalone, { left: box.left, top: box.top, width: box.width, minHeight: 0 });
                }
                const shape = gridShape(standalone.length, box.width);
                const cellH = partHeight(standalone, shape.cellW);
                standalone.forEach(function(node, i) {
                    const r = Math.floor(i / shape.cols), c = i % shape.cols;
                    const inRow = Math.min(shape.cols, standalone.length - r * shape.cols);
                    const rowW = (box.width - cellGap * (inRow - 1)) / inRow;
                    placeCell(node, { left: box.left + c * (rowW + cellGap), top: box.top + r * (cellH + cellGap),
                                      width: rowW, height: cellH });
                });
                return shape.rows * cellH + cellGap * Math.max(0, shape.rows - 1);
            }

            /** Logical support components, stacked beside the flow. */
            function placeSideStack(pass, columns, stack) {
                const x = stack.width + 48;
                const width = Math.max(240, Math.min(420, stack.width * 0.55));
                let sideY = 0;
                columns.forEach(function(column) { sideY += fill(pass, column, { left: x, top: sideY, width: width, minHeight: 0 }) + gap; });
                return { height: Math.max(stack.height, sideY - gap), cross: 48 + width };
            }

            /** Cross-cutting layers as columns: each spans the whole stack, its parts share that height. */
            function placeColumns(pass, columns, stack) {
                // The readable width of a cross-cutting column with one part per row.
                const colWidth = columns.length > 3 ? 176 : 200;
                let x = stack.width + 48, height = stack.height;
                columns.forEach(function(column) {
                    const grid = columnGrid(pass, column, { width: colWidth, stackHeight: stack.height });
                    height = Math.max(height, fill(pass, column, { left: x, top: 0, width: grid.width, minHeight: stack.height, gridCols: grid.cols }));
                    x += grid.width + colGap;
                });
                return { height: height, cross: columns.length ? x - colGap - stack.width : 0 };
            }

            /** How many parts per row a cross-cutting column needs to stay within the stack's
             *  height, and the width that takes: one part per row while they fit, more side by
             *  side when they do not, so a long column never runs below the stack. */
            function columnGrid(pass, column, limits) {
                const kids = column.children();
                const cell = limits.width - pad * 2;
                let cols = 1;
                for (let fit = 1; fit <= Math.min(columnGridLimit, kids.length); fit++) {
                    const rows = Math.ceil(kids.length / fit);
                    cols = Math.ceil(kids.length / rows);
                    if (pad * 2 + rows * partHeight(kids, cell) + cellGap * (rows - 1) <= limits.stackHeight) break;
                }
                // An opened part is laid out inside the column: two cells wide, so its parts are readable (BUG-085).
                if (holdsOpened(pass, kids)) cols = Math.max(cols, 2);
                return { cols: cols, width: pad * 2 + cols * cell + cellGap * (cols - 1) };
            }

            function holdsOpened(pass, kids) {
                return !pass.closedOnly && kids.some(function(kid) { return kid.isParent(); });
            }

            /** Every part of a container is the same size: the tallest label at `cellW` sets it. */
            function partHeight(kids, cellW) {
                return kids.reduce(function(m, kid) {
                    const lines = String(kid.data('label') || '').split('\n').reduce(function(a, line) {
                        return a + Math.max(1, Math.ceil((line.length * 7) / Math.max(40, cellW - 18)));
                    }, 0);
                    return Math.max(m, 14 + lines * 16.5);
                }, 40);
            }

            /** Place a container's parts on a grid inside `box.width`, and return its height.
             *  `box.gridCols` fixes the parts per row; otherwise as many as fit 180 px each. */
            function fill(pass, node, box) {
                const kids = node.children();
                if (!kids.length) return fillLeaf(pass, node, box);
                // A band or a column names itself above its box, within its own width: a wider title runs into its neighbour's.
                if (node.isOrphan()) node.data({ tw: Math.max(40, box.width - 8) });
                // A part that is open holds parts of its own: it is laid out inside its container (BUG-085).
                if (holdsOpened(pass, kids)) return fillOpened(pass, kids, box);
                return fillGrid(kids, box);
            }

            function fillLeaf(pass, node, box) {
                const h = Math.max(partHeight([node], box.width), box.minHeight || 44);
                node.data({ w: box.width, h: h, tw: box.width - 24 }).addClass('fitLabel');
                node.position({ x: box.left + box.width / 2, y: box.top + h / 2 });
                return h;
            }

            /** The grid of `count` parts in `inner` px, balanced: 5 parts over 2 columns are 3 + 2, never 2 + 2 + 1. */
            function gridShape(count, inner, gridCols) {
                const fit = Math.max(1, Math.min(count || 1, gridCols || Math.floor((inner + cellGap) / 200)));
                const rows = Math.ceil(count / fit);
                const cols = count ? Math.ceil(count / rows) : 1;
                return { rows: rows, cols: cols, cellW: (inner - cellGap * (cols - 1)) / cols };
            }

            // The Size overlay gives a box an `area`: 1 for the smallest box on screen, up to 6 for the largest. In the
            // layered picture the average box keeps the cell it has without the overlay; a larger one takes more of
            // its row, a smaller one less, down to half a cell (a narrower one could not hold its name).
            let sizeUnit = 1;
            function meanArea() {
                const areas = A.cy.nodes().filter(function(n) { return !n.isParent(); }).map(function(n) { return n.data('area') || 1; });
                return areas.length ? areas.reduce(function(a, v) { return a + v; }, 0) / areas.length : 1;
            }
            /** How much of its container a part takes, in cells: 1 for every part, except under the Size overlay. */
            function weightOf(kid) { return sizeUnit === 1 ? 1 : Math.max(0.5, (kid.data('area') || 1) / sizeUnit); }

            /** The Size overlay: the parts stand largest first, in rows that hold about as much weight as a row of
             *  equal parts holds parts. A part's share of its row's width is its share of the row's weight, and the
             *  row is as tall as its weight asks, so a part's area follows its weight. */
            function fillBySize(kids, box, shape) {
                const inner = box.width - pad * 2;
                const unit = partHeight(kids, shape.cellW);
                // A part narrower than this cannot hold its name: a row takes no more parts than fit at that width.
                const most = Math.max(1, Math.floor((inner + cellGap) / (120 + cellGap)));
                const rows = sizeRows(kids, shape.cols, most).map(function(cells, r, all) {
                    const weight = cells.reduce(function(a, kid) { return a + weightOf(kid); }, 0);
                    // A short last row keeps the scale of the rows above it instead of stretching over the width.
                    const short = most > 1 && r === all.length - 1 && weight < shape.cols - 0.5;
                    const scale = short ? shape.cols : weight;
                    const free = inner - cellGap * (cells.length - 1);
                    const widths = cells.map(function(kid) { return free * weightOf(kid) / scale; });
                    const text = cells.reduce(function(m, kid, i) { return Math.max(m, partHeight([kid], widths[i])); }, 0);
                    return { cells: cells, widths: widths, height: Math.max(text, unit * scale / shape.cols) };
                });
                const used = rows.reduce(function(a, row) { return a + row.height; }, 0);
                // A cross-cutting column is as tall as the stack: one row takes the spare height, several share it between them.
                const spare = box.minHeight ? box.minHeight - pad * 2 - used - cellGap * (rows.length - 1) : 0;
                if (rows.length === 1 && spare > 0) rows[0].height += spare;
                const rowGap = rows.length > 1 && spare > 0 ? cellGap + spare / (rows.length - 1) : cellGap;
                let y = box.top + pad;
                rows.forEach(function(row) {
                    let x = box.left + pad;
                    row.cells.forEach(function(kid, i) {
                        placeCell(kid, { left: x, top: y, width: row.widths[i], height: row.height });
                        x += row.widths[i] + cellGap;
                    });
                    y += row.height + rowGap;
                });
                return Math.max(box.minHeight || 0, y - rowGap + pad - box.top);
            }

            function sizeRows(kids, cols, most) {
                const sorted = kids.toArray().sort(function(a, b) { return weightOf(b) - weightOf(a); });
                /** @type {any[][]} */
                const rows = [];
                let row = [], weight = 0;
                sorted.forEach(function(kid) {
                    if (row.length && (row.length >= most || weight + weightOf(kid) / 2 > cols)) { rows.push(row); row = []; weight = 0; }
                    row.push(kid);
                    weight += weightOf(kid);
                });
                if (row.length) rows.push(row);
                return rows;
            }

            function fillGrid(kids, box) {
                const inner = box.width - pad * 2;
                const shape = gridShape(kids.length, inner, box.gridCols);
                if (sizeUnit !== 1) return fillBySize(kids, box, shape);
                const rows = shape.rows, cols = shape.cols;
                const cellH = gridCellHeight(rows, partHeight(kids, shape.cellW), box.minHeight);
                const rowGap = rows > 1 && box.minHeight
                    ? Math.max(cellGap, (box.minHeight - pad * 2 - rows * cellH) / (rows - 1)) : cellGap;
                kids.forEach(function(kid, i) {
                    const r = Math.floor(i / cols), c = i % cols;
                    // The last row may be short: its parts share the width, leaving no gap.
                    const inRow = Math.min(cols, kids.length - r * cols);
                    const rowW = (inner - cellGap * (inRow - 1)) / inRow;
                    placeCell(kid, { left: box.left + pad + c * (rowW + cellGap), top: box.top + pad + r * (cellH + rowGap),
                                     width: rowW, height: cellH });
                });
                return Math.max(box.minHeight || 0, pad * 2 + rows * cellH + rowGap * (rows - 1));
            }

            /** A cross-cutting column is as tall as the stack, but its parts keep a readable size: the spare
             *  height goes between them rather than into giant boxes. One part alone fills its column; several
             *  keep a readable size and share the spare height, so the column still spans the whole stack. */
            function gridCellHeight(rows, textH, minHeight) {
                const spread = minHeight ? (minHeight - pad * 2 - cellGap * (rows - 1)) / rows : 0;
                return rows > 1 ? Math.max(textH, Math.min(spread, 132)) : Math.max(textH, spread);
            }

            function placeCell(kid, cell) {
                kid.data({ w: cell.width, tw: Math.max(40, cell.width - 16), h: cell.height }).addClass('fitLabel');
                kid.position({ x: cell.left + cell.width / 2, y: cell.top + cell.height / 2 });
            }

            /** Room above an opened part for its title, which is drawn over the top edge of its box. */
            function titleRoom(node, width) {
                const lines = String(node.data('label') || '').split('\n').reduce(function(a, line) {
                    return a + Math.max(1, Math.ceil((line.length * 6.6) / Math.max(40, width - 24)));
                }, 0);
                return 2 + lines * 19;
            }

            /** A container that holds opened parts (BUG-085). Its closed parts keep the grid they have in a
             *  container with nothing open. Each opened part takes a row of its own, the full width, after the
             *  grid row its place falls in, and is laid out inside by these same rules. The layers stay where
             *  they are relative to each other: opening a part only makes its own layer taller. */
            function fillOpened(pass, kids, box) {
                const inner = box.width - pad * 2;
                const closed = kids.filter(function(kid) { return !kid.isParent(); }).toArray();
                const shape = gridShape(closed.length, inner, box.gridCols);
                const cellH = closed.length ? partHeight(closed, shape.cellW) : 0;
                let y = box.top + pad;
                openedRows(kids, closed, shape).forEach(function(row) {
                    if (row.cells) {
                        placeRow(row.cells, { left: box.left + pad, top: y, width: inner, height: cellH });
                        y += cellH + cellGap;
                    } else {
                        y += titleRoom(row.part, inner);
                        row.part.data({ tw: Math.max(40, inner - 24) });
                        y += nest;
                        y += fill(pass, row.part, { left: box.left + pad + nest, top: y, width: inner - nest * 2, minHeight: 0 }) + nest + cellGap;
                    }
                });
                return Math.max(box.minHeight || 0, y - cellGap + pad - box.top);
            }

            /** The rows of an opened container, top to bottom: grid rows of closed parts, and each opened
             *  part after the grid row of the closed part before it, or first. */
            function openedRows(kids, closed, shape) {
                const opened = [];
                let seen = 0;
                kids.forEach(function(kid) {
                    if (kid.isParent()) opened.push({ part: kid, after: seen ? Math.floor((seen - 1) / shape.cols) : -1 });
                    else seen++;
                });
                /** @type {{ cells?: any[], part?: any }[]} */
                const sequence = [];
                const push = function(after) {
                    opened.filter(function(o) { return o.after === after; }).forEach(function(o) { sequence.push({ part: o.part }); });
                };
                push(-1);
                for (let r = 0; r < shape.rows; r++) {
                    sequence.push({ cells: closed.slice(r * shape.cols, (r + 1) * shape.cols) });
                    push(r);
                }
                return sequence;
            }

            /** The parts of one row share its width by their weight: equally, except under the Size overlay. */
            function placeRow(cells, row) {
                const weight = cells.reduce(function(a, kid) { return a + weightOf(kid); }, 0);
                const free = row.width - cellGap * (cells.length - 1);
                let x = row.left;
                cells.forEach(function(kid) {
                    const width = free * weightOf(kid) / weight;
                    placeCell(kid, { left: x, top: row.top, width: width, height: row.height });
                    x += width + cellGap;
                });
            }

            /** Users sit above the stack. */
            function placeActors(fullWidth) {
                const actors = A.cy.getElementById('code:actors');
                if (!actors.length) return;
                actors.data({ w: fullWidth, tw: fullWidth - 24, h: 30 });
                actors.position({ x: fullWidth / 2, y: -(gap + 15) });
            }

            /** External dependencies sit below everything above them: the stack and every column. */
            function placeExternal(pass, frame) {
                const external = A.cy.nodes().orphans().filter(function(n) { return n.data('kind') === 'externalGroup'; });
                external.forEach(function(group, i) {
                    const width = pass.logical && !group.isParent() ? Math.min(frame.bandWidth, 180) : frame.fullWidth;
                    fill(pass, group, { left: width === frame.fullWidth ? 0 : (frame.bandWidth - width) / 2,
                                        top: frame.top + i * 80, width: width, minHeight: 0 });
                });
            }

            /** A straight line between two boxes of one column runs through the boxes between them: it goes around, on the
             *  left, or on the right from a box in the right half of an opened part. `middle` is the centre of the stack. */
            function routeAround(middle) {
                const boxes = A.cy.nodes().filter(function(n) { return !n.isParent(); }).map(function(n) {
                    return { x: n.position('x'), y: n.position('y'), half: n.data('w') / 2 };
                });
                A.cy.edges().not('.reverse').forEach(function(e) {
                    const from = e.source().position(), to = e.target().position();
                    const top = Math.min(from.y, to.y), bottom = Math.max(from.y, to.y);
                    const blocked = boxes.some(function(b) {
                        return b.y > top + 1 && b.y < bottom - 1 && Math.abs(b.x - from.x) < b.half && Math.abs(b.x - to.x) < b.half;
                    });
                    if (!blocked) { e.removeData('arc'); return; }
                    const reach = 40 + (bottom - top) * 0.3;
                    const right = from.x + to.x > 2 * middle + 1;
                    e.data({ arc: (from.y < to.y) === right ? -reach : reach, side: right ? 'right' : 'left' });
                });
            }

            function frameBands(keepView, fitTo) {
                const target = fitTo ? A.cy.getElementById(fitTo) : null;
                if (target && target.length) A.cy.fit(target.union(target.descendants()), 40);
                else if (!keepView) A.cy.fit(A.cy.nodes().union(A.cy.edges('[arc]').not('.quiet')), 28);
            }
        })(/** @type {any} */ (window).MVArchitecture);
