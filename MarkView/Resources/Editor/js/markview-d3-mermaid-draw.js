        // ============================================================================
        // DRAWING OF THE MERMAID CANVAS (markview-d3-mermaid.js parses and lays it out):
        // the SVG with its groups, edges and draggable nodes, their popups and the bars.
        // ============================================================================

        // `view` is {container, theme, nodes, links, uniqueGroups, groupColorMap, groupBoxes}.
        function drawMermaidCanvas(view) {
            const {container, nodes, links} = view;
            const size = {w: container.clientWidth || 800, h: container.clientHeight || 600};
            container.innerHTML = '';

            // Popup element
            const popup = document.createElement('div');
            popup.className = 'canvas-popup';
            popup.id = 'popup-'+container.id;
            container.appendChild(popup);

            const svg = createMermaidSvg(view);
            const g = svg.append('g');
            appendMermaidArrowMarker(svg, view);
            drawMermaidGroups(g, view);
            resolveMermaidLinks(nodes, links);
            const {edgeGroup, edgeElements} = drawMermaidEdges(g, view, popup);
            const updateEdges = () => edgeElements.forEach(moveMermaidEdge);
            const nodeGroup = drawMermaidNodes(g, {view, popup, updateEdges});

            // Close popup on background click
            svg.on('click', () => { popup.style.display = 'none'; });
            enableMermaidZoom(svg, g, size);

            container.appendChild(mermaidFilterBar(view));
            container.appendChild(mermaidStatsBar(nodes, links));

            // Store references for filtering
            container._canvasData = {nodes, links, edgeElements, nodeGroup, edgeGroup, uniqueGroups: view.uniqueGroups};
        }

        function createMermaidSvg({container, theme}) {
            return diagramD3().select(container).append('svg')
                .attr('width','100%').attr('height','100%').style('background',theme.bg);
        }

        function appendMermaidArrowMarker(svg, {container, theme}) {
            svg.append('defs').append('marker')
                .attr('id','arr-'+container.id).attr('viewBox','0 -5 10 10')
                .attr('refX',9).attr('refY',0).attr('markerWidth',6).attr('markerHeight',6)
                .attr('orient','auto').append('path').attr('d','M0,-5L10,0L0,5').attr('fill',theme.linkColor);
        }

        // Group backgrounds (boxes from the layout)
        function drawMermaidGroups(g, {uniqueGroups, groupColorMap, groupBoxes}) {
            uniqueGroups.forEach(gName => {
                const box = groupBoxes[gName];
                if (!box) return;
                g.append('rect').attr('x',box.x).attr('y',box.y).attr('width',box.w).attr('height',box.h)
                    .attr('rx',8).attr('ry',8).attr('fill',groupColorMap[gName]||'#333')
                    .attr('fill-opacity',0.12).attr('stroke',groupColorMap[gName]||'#555').attr('stroke-opacity',0.3);
                g.append('text').attr('x',box.x+10).attr('y',box.y+20).attr('font-size',11)
                    .attr('fill','#9a9a9a').attr('font-weight','bold').text(gName);
            });
        }

        // Resolve link source/target to node objects
        function resolveMermaidLinks(nodes, links) {
            const nodeById = {};
            nodes.forEach(n => { nodeById[n.id] = n; });
            const resolve = end => typeof end === 'string' ? nodeById[end] : end;
            links.forEach(l => {
                l.srcNode = resolve(l.source);
                l.tgtNode = resolve(l.target);
            });
        }

        function mermaidNodeSize(n) {
            return {w: n.w||70, h: n.h||32};
        }

        // The point where the ray from a node's centre in direction (ux, uy) leaves its box.
        function mermaidBorderPoint(n, ux, uy) {
            const {w, h} = mermaidNodeSize(n);
            const t = Math.min(ux ? w/2/Math.abs(ux) : Infinity, uy ? h/2/Math.abs(uy) : Infinity);
            return [n.x + ux*t, n.y + uy*t];
        }

        // Edge ends sit on the node borders, not the centers (nodes are translucent)
        function mermaidEdgeEnds(l) {
            const a = l.srcNode, b = l.tgtNode;
            const dx = b.x - a.x, dy = b.y - a.y;
            const len = Math.hypot(dx, dy) || 1;
            const ux = dx/len, uy = dy/len;
            const p1 = mermaidBorderPoint(a, ux, uy), p2 = mermaidBorderPoint(b, -ux, -uy);
            return {x1:p1[0], y1:p1[1], x2:p2[0], y2:p2[1]};
        }

        function drawMermaidEdges(g, view, popup) {
            const edgeGroup = g.append('g');
            const edgeElements = [];
            view.links.forEach((l,i) => {
                if (!l.srcNode || !l.tgtNode) return;
                const ep = mermaidEdgeEnds(l);
                const line = drawMermaidEdgeLine(edgeGroup, view, ep).attr('data-idx',i);
                const labelEl = l.label ? drawMermaidEdgeLabel(edgeGroup, view.theme, ep, l.label).attr('data-idx',i) : null;

                edgeElements.push({line, labelEl, link: l});

                line.on('click', (event) => {
                    event.stopPropagation();
                    showMermaidPopup(popup, event, view.container, mermaidEdgePopupHTML(l, view.container));
                });
            });
            return {edgeGroup, edgeElements};
        }

        function drawMermaidEdgeLine(edgeGroup, {container, theme}, ep) {
            return edgeGroup.append('line')
                .attr('x1',ep.x1).attr('y1',ep.y1)
                .attr('x2',ep.x2).attr('y2',ep.y2)
                .attr('stroke',theme.linkColor).attr('stroke-width',1.5)
                .attr('marker-end','url(#arr-'+container.id+')')
                .style('cursor','pointer');
        }

        function drawMermaidEdgeLabel(edgeGroup, theme, ep, label) {
            return edgeGroup.append('text')
                .attr('x',(ep.x1+ep.x2)/2).attr('y',(ep.y1+ep.y2)/2-4)
                .attr('font-size',10).attr('fill',theme.isDark?'#c0c0c0':'#444').attr('text-anchor','middle')
                .attr('paint-order','stroke').attr('stroke',theme.bg).attr('stroke-width',4).attr('stroke-linejoin','round')
                .text(label).style('pointer-events','none');
        }

        // Follows a dragged node.
        function moveMermaidEdge({line, labelEl, link}) {
            if (!link.srcNode || !link.tgtNode) return;
            const ep = mermaidEdgeEnds(link);
            line.attr('x1',ep.x1).attr('y1',ep.y1).attr('x2',ep.x2).attr('y2',ep.y2);
            if (labelEl) labelEl.attr('x',(ep.x1+ep.x2)/2).attr('y',(ep.y1+ep.y2)/2-4);
        }

        function showMermaidPopup(popup, event, container, html) {
            const rect = container.getBoundingClientRect();
            showPopup(popup, event.pageX-rect.left, event.pageY-rect.top, html);
        }

        function mermaidEdgePopupHTML(l, container) {
            const esc = mermaidEscape;
            const evidence = l.evidence?`<div class="popup-actions"><button class="popup-btn" data-open-source="${esc(l.evidence)}">Evidence: ${esc(l.evidence)}</button></div>`:'';
            return `<div class="popup-title">${esc(l.srcNode.label)} → ${esc(l.tgtNode.label)}</div>
                         <div class="popup-type">${esc(l.label||'depends on')}</div>
                         ${evidence}
                         <div class="popup-actions">
                           <input class="popup-input" id="edge-prompt-${container.id}" placeholder="Ask AI to change..." />
                           <button class="popup-btn" data-ai-edit="${esc(container.id)}" data-ai-input="edge-prompt-${esc(container.id)}" data-ai-prefix="${esc('Change relationship between ' + l.srcNode.label + ' and ' + l.tgtNode.label + ': ')}">AI Edit</button>
                         </div>`;
        }

        function mermaidNodePopupHTML(n, container) {
            const esc = mermaidEscape;
            const group = n.group?'• '+esc(n.group):'';
            const note = n.note?`<div class="popup-type">${esc(n.note)}</div>`:'';
            const source = n.source?`<div class="popup-actions"><button class="popup-btn" data-open-source="${esc(n.source)}">Open ${esc(n.source)}</button></div>`:'';
            return `<div class="popup-title">${esc(n.label)}</div>
                         <div class="popup-type">[${esc(n.type)}] ${group}</div>
                         ${note}
                         ${source}
                         <div class="popup-actions">
                           <input class="popup-input" id="node-prompt-${container.id}" placeholder="Ask AI: remove, replace, modify..." />
                           <button class="popup-btn" data-ai-edit="${esc(container.id)}" data-ai-input="node-prompt-${esc(container.id)}" data-ai-prefix="${esc('Regarding ' + n.label + ': ')}">AI Edit</button>
                           <button class="popup-btn danger" data-ai-edit="${esc(container.id)}" data-ai-fixed="${esc('Remove ' + n.label + ' from the diagram and adjust connections')}">Delete</button>
                         </div>`;
        }

        // Nodes — draggable with edge updates
        function drawMermaidNodes(g, {view, popup, updateEdges}) {
            const nodeGroup = g.append('g');
            view.nodes.forEach(n => {
                const ng = appendMermaidNode(nodeGroup, n, updateEdges);
                appendMermaidNodeLabel(ng, n, view.theme.textColor);
                ng.on('click', (event) => {
                    event.stopPropagation();
                    showMermaidPopup(popup, event, view.container, mermaidNodePopupHTML(n, view.container));
                });
            });
            return nodeGroup;
        }

        function appendMermaidNode(nodeGroup, n, updateEdges) {
            const ng = nodeGroup.append('g')
                .attr('transform',`translate(${n.x},${n.y})`)
                .attr('data-id',n.id).attr('data-group',n.group||'')
                .style('cursor','grab')
                .call(diagramD3().drag()
                    .on('drag', function(event) {
                        n.x = event.x; n.y = event.y;
                        diagramD3().select(this).attr('transform',`translate(${n.x},${n.y})`);
                        updateEdges();
                    })
                );

            const {w, h} = mermaidNodeSize(n);
            ng.append('rect').attr('rx',6).attr('ry',6)
                .attr('width',w).attr('height',h)
                .attr('x',-w/2).attr('y',-h/2)
                .attr('fill',n.color).attr('fill-opacity',0.15)
                .attr('stroke',n.color).attr('stroke-width',1.5);
            return ng;
        }

        // Multi-line label support: split on <br/> or <br>
        function appendMermaidNodeLabel(ng, n, textColor) {
            const labelLines = mermaidLabelLines(n.label);
            const textEl = ng.append('text').attr('text-anchor','middle')
                .attr('font-size',11).attr('fill',textColor).style('pointer-events','none');
            labelLines.forEach((line, li) => {
                textEl.append('tspan').attr('x',0)
                    .attr('dy', li === 0 ? -(labelLines.length-1)*6 + 4 : 13)
                    .text(line.trim());
            });
        }

        function enableMermaidZoom(svg, g, {w, h}) {
            const zoom = diagramD3().zoom().scaleExtent([0.1,5]).on('zoom', e => g.attr('transform', e.transform));
            svg.call(zoom);

            // Auto-fit
            const graphBounds = g.node().getBBox();
            if (graphBounds.width > 0) {
                const scale = Math.min(w/(graphBounds.width+60), h/(graphBounds.height+60), 1.5);
                const tx = (w - graphBounds.width*scale)/2 - graphBounds.x*scale;
                const ty = (h - graphBounds.height*scale)/2 - graphBounds.y*scale;
                svg.call(zoom.transform, diagramD3().zoomIdentity.translate(tx,ty).scale(scale));
            }
        }

        // Filter + controls bar
        function mermaidFilterBar({container, theme, uniqueGroups}) {
            const filterBar = document.createElement('div');
            filterBar.style.cssText = 'position:absolute;top:4px;left:4px;display:flex;gap:3px;flex-wrap:wrap;max-width:80%;';
            const btnStyle = `padding:2px 6px;border:1px solid ${mermaidToken('--border-color')};background:${mermaidToken('--bg-secondary')};color:${theme.textColor};border-radius:3px;font-size:calc(9px * var(--ui-scale, 1));cursor:pointer;`;

            // "All" filter
            const allBtn = document.createElement('button');
            allBtn.style.cssText = btnStyle;
            allBtn.textContent = 'All';
            allBtn.addEventListener('click', () => filterCanvasGroup(container.id, 'all'));
            filterBar.appendChild(allBtn);

            // Group filter buttons
            uniqueGroups.forEach(gName => {
                const btn = document.createElement('button');
                btn.style.cssText = btnStyle;
                btn.textContent = gName;
                btn.onclick = () => filterCanvasGroup(container.id, gName);
                filterBar.appendChild(btn);
            });
            return filterBar;
        }

        function mermaidStatsBar(nodes, links) {
            // Bottom controls
            const ctrl = document.createElement('div');
            ctrl.style.cssText = 'position:absolute;bottom:4px;right:4px;display:flex;gap:4px;align-items:center;';
            ctrl.innerHTML = `
                <span style="font-size:calc(8px * var(--ui-scale, 1));color:#808080;">${nodes.length} nodes, ${links.length} edges</span>
            `;
            return ctrl;
        }
