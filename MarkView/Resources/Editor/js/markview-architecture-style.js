        // X-Ray tab: the Cytoscape stylesheet of the graph, coloured from the current theme.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const { palette, ui } = A;
            Object.assign(A, { stylesheet });

            function stylesheet() {
                const c = palette();
                return [].concat(partStyles(c), containerStyles(c), stateStyles(c), edgeStyles(c));
            }

            /** A box by what it stands for: folder, file, section, entity, change, external. */
            /** How strongly a box is filled with its colour. Without an overlay the colour names the box's role and the
             *  outline carries it; under an overlay the colour is the message, so the box wears it. */
            function fillStrength() { return A.overlayApplies() && ui.overlay !== 'none' ? 0.36 : 0.14; }

            function partStyles(c) {
                return [
                    { selector: 'node', style: {
                        'shape': 'round-rectangle', 'width': 'data(w)', 'height': 'data(h)',
                        'background-color': c.node, 'border-width': 1, 'border-color': c.line,
                        'label': 'data(label)', 'color': c.text, 'font-size': 10.5,
                        'font-family': '-apple-system, "SF Pro Text", sans-serif',
                        'text-valign': 'center', 'text-halign': 'center', 'text-wrap': 'wrap', 'text-max-width': 'data(tw)',
                        'line-height': 1.3 } },
                    { selector: 'node[fill != ""]', style: { 'border-color': 'data(fill)', 'border-width': 2,
                        'background-color': 'data(fill)', 'background-opacity': fillStrength() } },
                    { selector: 'node.expandable', style: { 'border-style': 'solid', 'border-width': 1.5 } },
                    { selector: 'node.file, node.doc', style: { 'font-size': 10, 'font-family': '"SF Mono", Menlo, monospace' } },
                    // A path has no spaces to wrap at. In the layered Code view its label breaks inside the word, so it stays in its
                    // cell: a label wider than the cell widens the container around it (BUG-085).
                    { selector: 'node.fitLabel', style: { 'text-overflow-wrap': 'anywhere' } },
                    { selector: 'node.section', style: { 'font-size': 10, 'border-style': 'dotted' } },
                    // Contents of a file: collection → type → item.
                    { selector: 'node.collection', style: { 'font-weight': 600, 'border-style': 'double', 'border-width': 3 } },
                    { selector: 'node.group', style: { 'font-size': 10, 'border-style': 'solid' } },
                    { selector: 'node.entity', style: { 'font-size': 9.5, 'border-style': 'dotted', 'text-max-width': 200 } },
                    // Boxes that carry their description: smaller type, so the whole text is read in place.
                    { selector: 'node.described', style: { 'font-size': 8.5, 'line-height': 1.2, 'text-max-width': 'data(tw)' } },
                    // The layered picture is shrunk to the window: its boxes are set in larger type, so the names still read.
                    { selector: 'node.fitLabel', style: { 'font-size': 13, 'line-height': 1.25 } },
                    // What changed inside a file (PR X-Ray).
                    { selector: 'node.changePart', style: { 'font-size': 10, 'border-style': 'solid' } },
                    { selector: 'node.change', style: { 'font-size': 9.5, 'border-color': '#d29922', 'border-width': 1.5, 'text-max-width': 220 } },
                    { selector: 'node.external, node.externalGroup', style: { 'border-style': 'dashed', 'color': c.mute } },
                    { selector: 'node.moduleRef', style: { 'border-style': 'dotted' } },
                    // Deployment: a command of a job, and the caption of a column.
                    { selector: 'node.step', style: { 'font-size': 10, 'font-family': '"SF Mono", Menlo, monospace', 'text-overflow-wrap': 'anywhere' } },
                    { selector: 'node.heading', style: { 'background-opacity': 0, 'border-width': 0, 'color': c.mute, 'font-size': 13,
                        'font-weight': 600, 'events': 'no' } },
                ];
            }

            /** An opened box that holds its parts, and the captions of the layered overview. */
            function containerStyles(c) {
                return [
                    { selector: 'node.box', style: {
                        'shape': 'round-rectangle', 'background-color': c.box, 'background-opacity': c.boxAlpha,
                        'border-color': c.boxLine, 'border-width': 1, 'text-valign': 'top', 'text-halign': 'center',
                        'text-margin-y': -4, 'font-weight': 600, 'padding': 14, 'color': c.mute } },
                    // Containers keep a light fill; the overlay colour goes on the outline.
                    { selector: 'node.box[fill != ""]', style: { 'background-color': c.box, 'background-opacity': c.boxAlpha, 'border-color': 'data(fill)', 'border-width': 2 } },
                    // Layered Code overview: a band wears the colour of its layer and names itself above.
                    { selector: 'node.layer.box', style: { 'background-color': 'data(fill)', 'background-opacity': 0.08,
                        'border-color': 'data(fill)', 'border-width': 1.5, 'color': c.text, 'font-size': 15, 'text-margin-y': -6 } },
                    // Who the system serves: a caption above the stack, not a part of the model.
                    { selector: 'node.actors', style: { 'background-opacity': 0, 'border-style': 'dashed', 'border-color': c.mute,
                        'color': c.mute, 'font-weight': 600, 'events': 'no' } },
                ];
            }

            /** Dimmed, changed, removed, selected and pressed. */
            function stateStyles(c) {
                return [
                    { selector: 'node[dimmed = 1]', style: { 'opacity': c.dim } },
                    // A change is marked whatever overlay colours the node: a halo behind a changed part, and a removed
                    // file with a dashed red outline (its name carries a cross), so neither depends on the fill.
                    { selector: 'node[changed = 1]', style: { 'underlay-color': c.info, 'underlay-opacity': 0.3, 'underlay-padding': 5,
                        'underlay-shape': 'round-rectangle', 'underlay-corner-radius': 8 } },
                    { selector: 'node[removed = 1]', style: { 'border-style': 'dashed', 'border-color': c.bad, 'border-width': 2,
                        'underlay-color': c.bad, 'underlay-opacity': 0.22 } },
                    // Development view: what is the same as the session baseline is dimmed; what differs is outlined by
                    // its status (the WIP badge is drawn over the graph). A tab with a comparison of its own gets no
                    // status outline: `dev` is empty there.
                    { selector: 'node[devDimmed = 1]', style: { 'opacity': c.dim } },
                    { selector: 'node[dev = "added"]', style: { 'border-color': c.ok, 'border-width': 2.5 } },
                    { selector: 'node[dev = "modified"]', style: { 'border-color': c.warn, 'border-width': 2.5 } },
                    { selector: 'node[dev = "removed"]', style: { 'border-style': 'dashed', 'border-color': c.bad, 'border-width': 2,
                        'underlay-color': c.bad, 'underlay-opacity': 0.22, 'underlay-padding': 5, 'underlay-shape': 'round-rectangle' } },
                    // Replace Cytoscape's default selection fill (solid blue) with an accent outline.
                    { selector: 'node:selected', style: { 'border-color': c.accent, 'border-width': 2.5, 'background-color': c.node, 'background-opacity': 1 } },
                    { selector: 'node.box:selected', style: { 'background-color': c.box, 'background-opacity': c.boxAlpha, 'border-color': c.accent } },
                    { selector: 'node[fill != ""]:selected', style: { 'background-color': 'data(fill)', 'background-opacity': fillStrength() + 0.06 } },
                    { selector: 'node:active, edge:active', style: { 'overlay-opacity': 0 } },
                ];
            }

            /** Links, and how they fade, light up or read as inferred. */
            function edgeStyles(c) {
                return [
                    { selector: 'edge', style: {
                        'width': 'mapData(weight, 1, 20, 1, 3.5)', 'line-color': c.line, 'target-arrow-color': c.line,
                        'target-arrow-shape': 'triangle', 'arrow-scale': 0.7, 'curve-style': 'bezier', 'opacity': 0.68, 'events': 'yes' } },
                    { selector: 'edge[label != ""]', style: { 'label': 'data(label)', 'font-size': 9, 'color': c.mute,
                        'text-background-color': c.bg, 'text-background-opacity': 1, 'text-background-padding': 2 } },
                    { selector: 'edge[links]', style: { 'label': 'data(links)', 'font-size': 10, 'color': c.mute,
                        'text-background-color': c.bg, 'text-background-opacity': 1, 'text-background-padding': 2 } },
                    { selector: 'edge[both]', style: { 'source-arrow-shape': 'triangle', 'source-arrow-color': c.line } },
                    // Between two boxes of one column with others in between: a curve beside the column (`routeAround`).
                    { selector: 'edge[arc]', style: { 'curve-style': 'unbundled-bezier', 'edge-distances': 'endpoints', 'control-point-distances': 'data(arc)', 'control-point-weights': 0.5 } },
                    { selector: 'edge[arc][side = "left"]', style: { 'source-endpoint': '-50% 0%', 'target-endpoint': '-50% 0%' } },
                    { selector: 'edge[arc][side = "right"]', style: { 'source-endpoint': '50% 0%', 'target-endpoint': '50% 0%' } },
                    { selector: 'edge.faded', style: { 'opacity': ui.view === 'code' ? 0 : 0.12 } },
                    { selector: 'node.appearing', style: { 'opacity': 0 } },
                    // Links a pull request adds (green) or removes (red, dashed).
                    { selector: 'edge[kind = "added"]', style: { 'line-color': c.ok, 'target-arrow-color': c.ok, 'width': 2.5, 'opacity': 1 } },
                    { selector: 'edge[kind = "removed"]', style: { 'line-color': c.bad, 'target-arrow-color': c.bad, 'width': 2.5, 'line-style': 'dashed', 'opacity': 1 } },
                    { selector: 'node[provisional = 1]', style: { 'border-style': 'dashed' } },
                    // Code view: draft layers dotted, AI-inferred dependencies dashed; scanner facts stay solid.
                    { selector: 'node.draft', style: { 'border-style': 'dotted' } },
                    { selector: 'edge.inference', style: { 'line-style': 'dashed' } },
                    // Related sections the AI found in the Book: dashed, muted, their reason in the panel.
                    { selector: 'edge[kind = "related"]', style: { 'line-style': 'dashed', 'line-color': c.mute, 'target-arrow-color': c.mute, 'label': '', 'opacity': 0.7 } },
                    // Development view: a link follows its ends.
                    { selector: 'edge[devDimmed = 1]', style: { 'opacity': ui.view === 'code' ? 0 : 0.1 } },
                    { selector: 'edge.quiet', style: { 'opacity': 0, 'events': 'no' } },
                    { selector: 'edge[wip = 1]', style: { 'line-color': c.warn, 'target-arrow-color': c.warn } },
                    { selector: 'edge.hot', style: { 'line-color': c.accent, 'target-arrow-color': c.accent, 'source-arrow-color': c.accent, 'opacity': 1, 'events': 'yes' } },
                    { selector: 'node.contextDim', style: { 'opacity': 0.28 } },
                    { selector: 'edge.hot.incoming', style: { 'line-color': c.info, 'target-arrow-color': c.info } },
                    { selector: 'edge.hot.outgoing', style: { 'line-color': c.warn, 'target-arrow-color': c.warn } },
                    { selector: 'edge.reverse', style: { 'opacity': 0, 'events': 'no' } },
                    { selector: 'edge.reverse.hot', style: { 'opacity': 1, 'events': 'yes' } },
                ];
            }
        })(/** @type {any} */ (window).MVArchitecture);
