        // X-Ray tab: laying the graph out: the layered bands, or ELK with the direction that fills the canvas best.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const { layeredBands, ui } = A;
            Object.assign(A, { layout });

            // More than this many children are packed even when linked: a flow of dozens of files that
            // reference one another spreads them over a huge area (BUG-012: MarkView/Models, 73 files,
            // filled 2% of its box; packed, 61%).
            const flowLimit = 20;

            /** Lay the graph out; `fitTo` zooms to that node afterwards, `keepView` leaves pan and zoom alone. */
            function layout(fitTo, keepView) {
                if (!A.cy) return;
                const token = ++A.flowToken;
                const count = A.cy.nodes().length;
                if (ui.view === 'deployment' && !ui.prTab) {
                    A.deploymentLayout(keepView, fitTo);
                    A.cy.nodes('.appearing').removeClass('appearing');
                    return;
                }
                if (drawsBands(count) && layeredBands(keepView, fitTo)) {
                    A.cy.nodes('.appearing').removeClass('appearing');
                    return;
                }
                const request = layoutRequest(fitTo, keepView, count);
                if (!choosesDirection(request)) { run(request, request.bands ? undefined : ui.flow); return; }
                chooseDirection(request).then(function(direction) {
                    if (token !== A.flowToken || !A.cy) return;
                    ui.flow = direction;
                    run(request, direction);
                });
            }

            function drawsBands(count) {
                return (ui.view === 'code' || ui.view === 'logical') && count;
            }

            /** What one ELK layout of the current graph is asked to do. */
            function layoutRequest(fitTo, keepView, count) {
                // Every box is laid out on its own: children with few links between them (a
                // notes folder, a list of files) are packed into a rectangle instead of one tall
                // column; linked ones follow the flow of their links. The top level is packed to
                // the window's shape.
                const topSparse = (ui.view === 'logical' && A.overviewClipped) || sparse(A.cy.nodes().orphans());
                const bands = ui.view === 'code' && A.cy.nodes().every(function(n) { return n.data('kind') === 'layer' || n.data('kind') === 'externalGroup'; });
                // Boxes inside a box flow to the right, as they always did.
                const layered = layeredFor(bands ? 'DOWN' : 'RIGHT');
                return { fitTo: fitTo, keepView: keepView, count: count, topSparse: topSparse, bands: bands, layered: layered };
            }

            function sparse(children) {
                if (children.length > flowLimit) return true;
                const ids = new Set(children.map(function(n) { return n.id(); }));
                const links = children.connectedEdges().filter(function(e) { return ids.has(e.source().id()) && ids.has(e.target().id()); }).length;
                return links < 0.25 * children.length;
            }

            function packed(ratio) {
                return { 'elk.algorithm': 'rectpacking', 'elk.aspectRatio': String(ratio), 'elk.spacing.nodeNode': 14,
                         'elk.padding': '[top=30,left=14,bottom=14,right=14]' };
            }

            function layeredFor(direction) {
                return {
                    'elk.algorithm': 'layered', 'elk.direction': direction,
                    'elk.layered.spacing.nodeNodeBetweenLayers': 46, 'elk.spacing.nodeNode': 18,
                    'elk.padding': '[top=30,left=14,bottom=14,right=14]',
                    'elk.layered.crossingMinimization.strategy': 'LAYER_SWEEP',
                    // Keep document order (sections, files) where edges allow it.
                    'elk.layered.considerModelOrder.strategy': 'NODES_AND_EDGES',
                };
            }

            // The top level of a connected graph flows to the right or downwards, whichever fills the canvas better (BUG-111):
            // a chain of components laid out to the right is as wide as the chain is long and as high as one box, so on a
            // canvas that is nearly as tall as it is wide the fit shrank it to a thin strip of unreadable labels.
            function elkOptions(request, direction) {
                return {
                    name: 'elk', nodeDimensionsIncludeLabels: false,
                    elk: Object.assign({ 'elk.hierarchyHandling': 'SEPARATE_CHILDREN' }, topLevelOptions(request, direction)),
                    nodeLayoutOptions: function(node) {
                        if (!node.isParent()) return {};
                        return sparse(node.children()) ? packed(1.6) : request.layered;
                    },
                };
            }

            function topLevelOptions(request, direction) {
                if (request.topSparse) return packed(Math.max(0.5, A.cy.width() / Math.max(1, A.cy.height())));
                return direction ? layeredFor(direction) : request.layered;
            }

            function run(request, direction) {
                A.cy.layout(Object.assign(elkOptions(request, direction), {
                    fit: !request.fitTo && !request.keepView, padding: 28,
                    animate: ui.view !== 'code' && ui.view !== 'logical' && request.count < 200, animationDuration: 420,
                    stop: function() { settle(request.fitTo); },
                })).run();
            }

            /** After the layout: fade the new boxes in and zoom to the node asked for. */
            function settle(fitTo) {
                A.cy.nodes('.appearing').animate({ style: { opacity: 1 } }, { duration: 350, complete: function() {
                    A.cy.nodes('.appearing').removeClass('appearing').removeStyle('opacity');
                } });
                if (!fitTo) return;
                const target = A.cy.getElementById(fitTo);
                if (!target.length) return;
                const elements = target.union(target.descendants()).union(target.neighborhood());
                if (ui.view === 'code') A.cy.fit(elements, 40);
                else A.cy.animate({ fit: { eles: elements, padding: 40 }, duration: 260 });
            }

            function choosesDirection(request) {
                return !request.topSparse && !request.bands && ui.view !== 'code' && !request.fitTo
                    && A.cy.nodes().orphans().length > 2 && request.count <= 150;
            }

            /** Each direction is tried on a copy of the graph that is never drawn; the one that can be shown larger wins. */
            function chooseDirection(request) {
                const canvas = { width: A.cy.width(), height: A.cy.height() };
                return scaleOf(request, 'RIGHT', canvas).then(function(right) {
                    return scaleOf(request, 'DOWN', canvas).then(function(down) { return down > right * 1.15 ? 'DOWN' : 'RIGHT'; });
                });
            }

            /** How large the graph could be shown when it flows in `direction`; 0 when the trial fails. */
            function scaleOf(request, direction, canvas) {
                return new Promise(function(resolve) {
                    let copy = null;
                    const finish = function() {
                        const box = copy.nodes().boundingBox({ includeLabels: false });
                        copy.destroy();
                        resolve(Math.min((canvas.width - 56) / Math.max(1, box.w), (canvas.height - 56) / Math.max(1, box.h)));
                    };
                    try {
                        copy = /** @type {any} */ (window).cytoscape({ headless: true, styleEnabled: true, style: A.cy.style().json(), elements: A.cy.elements().jsons() });
                        const trial = copy.layout(Object.assign(elkOptions(request, direction), { fit: false, animate: false }));
                        trial.one('layoutstop', finish);
                        trial.run();
                    } catch (e) { if (copy) copy.destroy(); resolve(0); }   // this direction cannot be tried: the other one wins
                });
            }
        })(/** @type {any} */ (window).MVArchitecture);
