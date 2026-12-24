        // D3 INTERACTIVE CANVAS FOR MERMAID DIAGRAMS
        // ============================================================================

        // The libraries are read from the window: they are plain scripts, and d3 is loaded before the bundle.
        function diagramD3() { return /** @type {any} */ (window).d3; }
        function mermaidToken(name) { return /** @type {any} */ (window).MarkViewThemes.token(name); }
        function mermaidEscape(value) { return /** @type {any} */ (window).mvKit.escapeHtml(value); }

        function initMermaidCanvas(container, mermaidSource) {
            if (!loadMermaidCanvasLibraries(container, mermaidSource)) return;

            const theme = mermaidCanvasTheme();
            const {nodes, links, direction} = parseMermaid(mermaidSource);
            if (nodes.length === 0) { container.innerHTML = '<div style="padding:20px;color:#808080;font-size:calc(11px * var(--ui-scale, 1));">No nodes found</div>'; return; }

            const {uniqueGroups, groupColorMap} = styleMermaidNodes(nodes);
            nodes.forEach(sizeMermaidNode);
            const layoutDone = layoutMermaidGraph({nodes, links, uniqueGroups, direction});
            const draw = groupBoxes => drawMermaidCanvas({container, theme, nodes, links, uniqueGroups, groupColorMap, groupBoxes});
            layoutDone.then(draw).catch(err => {
                container.innerHTML = '<div style="padding:20px;color:#f44747;font-size:11px;">Layout failed: ' + mermaidEscape(err && err.message || err) + '</div>';
            });
        }

        // False while a library is missing; the ELK case calls initMermaidCanvas again once it has loaded.
        function loadMermaidCanvasLibraries(container, mermaidSource) {
            if (typeof d3 === 'undefined') {
                container.innerHTML = '<div style="padding:20px;color:#808080;">Loading libraries...</div>';
                return false;
            }
            if (typeof ELK === 'undefined') {
                // ELK (layered layout) is large: loaded when the first diagram needs it.
                const tag = document.createElement('script');
                tag.src = 'vendor/js/elk.bundled.js';
                tag.onload = () => initMermaidCanvas(container, mermaidSource);
                tag.onerror = () => { container.innerHTML = '<div style="padding:20px;color:#808080;">Layout engine failed to load</div>'; };
                document.head.appendChild(tag);
                return false;
            }
            return true;
        }

        function mermaidCanvasTheme() {
            const isDark = document.documentElement.getAttribute('data-theme') !== 'light';
            return {
                isDark,
                bg: mermaidToken('--bg-primary'),
                textColor: mermaidToken('--text-primary'),
                linkColor: isDark ? '#555' : '#bbb'
            };
        }

        const MERMAID_TYPE_COLORS = {service:'#4ec9b0',database:'#c586c0',api:'#569cd6',queue:'#ce9178',
            system:'#9cdcfe',gateway:'#dcdcaa',cache:'#d7ba7d',pipeline:'#dcdcaa',
            worker:'#ce9178',scheduler:'#c586c0',process:'#4ec9b0',strategy:'#569cd6',
            risk:'#f44747',instrument:'#c586c0',ui:'#9cdcfe',library:'#808080',external:'#f44747',
            data:'#c586c0',decision:'#d7ba7d',actor:'#9cdcfe',config:'#808080',default:'#808080'};
        const MERMAID_GROUP_COLORS = ['#264f78','#2d4a22','#4a2d22','#2d2d4a','#4a4a22','#224a4a'];
        // Words of a label that suggest its type, tried in this order.
        /** @type {Array<[string, string[]]>} */
        const MERMAID_TYPE_WORDS = [
            ['database', ['db', 'database', 'postgres', 'redis', 'mongo', 'sql']],
            ['api', ['api', 'endpoint', 'rest', 'grpc']],
            ['queue', ['queue', 'kafka', 'rabbit', 'nats']],
            ['gateway', ['gateway', 'nginx', 'proxy', 'cdn']],
            ['pipeline', ['pipeline', 'flow', 'stage']],
            ['service', ['service', 'svc', 'worker']]
        ];

        function guessMermaidType(label) {
            const l = label.toLowerCase();
            const match = MERMAID_TYPE_WORDS.find(([, words]) => words.some(word => l.includes(word)));
            return match ? match[0] : 'default';
        }

        // Gives each node its type and colour, and each group its colour.
        function styleMermaidNodes(nodes) {
            nodes.forEach(n => { n.type = n.kind || guessMermaidType(n.label); n.color = MERMAID_TYPE_COLORS[n.type] || MERMAID_TYPE_COLORS.default; });
            const uniqueGroups = [...new Set(nodes.map(n=>n.group).filter(Boolean))];
            const groupColorMap = {};
            uniqueGroups.forEach((g,i) => { groupColorMap[g] = MERMAID_GROUP_COLORS[i % MERMAID_GROUP_COLORS.length]; });
            return {uniqueGroups, groupColorMap};
        }

        function mermaidLabelLines(label) {
            return label.replace(/<br\s*\/?>/gi, '\n').split('\n');
        }

        // Node sizes from their labels
        function sizeMermaidNode(n) {
            const lines = mermaidLabelLines(n.label);
            const maxLineLen = Math.max(...lines.map(l => l.trim().length));
            n.w = Math.max(maxLineLen * 7.5 + 24, 80);
            n.h = 24 + lines.length * 14;
        }

        // ELK layered layout: groups are compound nodes, so members stay together without overlaps
        function mermaidElkGraph({nodes, links, uniqueGroups, direction}) {
            // Layers are far enough apart for the longest edge label to sit between two nodes
            const labelRoom = Math.max(70, Math.max(0, ...links.map(l => (l.label||'').length)) * 6.2 + 50);
            const elkGraph = {
                id: 'root',
                layoutOptions: {
                    'elk.algorithm': 'layered',
                    'elk.direction': direction === 'TB' ? 'DOWN' : 'RIGHT',
                    'elk.hierarchyHandling': 'INCLUDE_CHILDREN',
                    'elk.layered.spacing.nodeNodeBetweenLayers': String(labelRoom),
                    'elk.spacing.nodeNode': '34',
                    'elk.spacing.edgeNode': '24',
                    'elk.layered.considerModelOrder.strategy': 'NODES_AND_EDGES',
                    'elk.padding': '[top=30,left=30,bottom=30,right=30]'
                },
                children: [],
                edges: links.map((l, i) => ({id: 'e' + i, sources: [l.source], targets: [l.target]}))
            };
            const elkNode = n => ({id: n.id, width: n.w, height: n.h});
            uniqueGroups.forEach(gName => {
                elkGraph.children.push({
                    id: 'group_' + gName,
                    layoutOptions: {'elk.padding': '[top=34,left=18,bottom=18,right=18]',
                                    'elk.layered.spacing.nodeNodeBetweenLayers': String(labelRoom), 'elk.spacing.nodeNode': '34'},
                    children: nodes.filter(n => n.group === gName).map(elkNode)
                });
            });
            nodes.filter(n => !n.group).forEach(n => elkGraph.children.push(elkNode(n)));
            return elkGraph;
        }

        // Writes each node's centre into it and resolves to the boxes of the groups.
        function layoutMermaidGraph(graph) {
            const nodeById = {};
            graph.nodes.forEach(n => { nodeById[n.id] = n; });
            const groupBoxes = {};
            return new ELK().layout(mermaidElkGraph(graph)).then(laid => {
                placeElkItems(laid.children, {x: 0, y: 0}, nodeById, groupBoxes);
                return groupBoxes;
            });
        }

        // Absolute centers: ELK positions are relative to the parent group.
        function placeElkItems(items, origin, nodeById, groupBoxes) {
            (items || []).forEach(item => {
                const x = origin.x + item.x, y = origin.y + item.y;
                if (item.id.startsWith('group_')) {
                    groupBoxes[item.id.slice(6)] = {x, y, w: item.width, h: item.height};
                    placeElkItems(item.children, {x, y}, nodeById, groupBoxes);
                    return;
                }
                const n = nodeById[item.id];
                if (n) { n.x = x + item.width / 2; n.y = y + item.height / 2; }
            });
        }

        // "path/File.swift:42" -> opens the project file (the line is not used yet)
        function openDiagramSource(ref) {
            const path = String(ref).split(':')[0];
            if (path) sendToSwift('canvasOpenFile', {path: path});
        }

        function showPopup(popup, x, y, html) {
            popup.innerHTML = html;
            popup.querySelectorAll('[data-open-source]').forEach(btn => {
                btn.addEventListener('click', () => openDiagramSource(btn.getAttribute('data-open-source')));
            });
            popup.querySelectorAll('[data-ai-edit]').forEach(btn => {
                btn.addEventListener('click', () => {
                    const cid = btn.getAttribute('data-ai-edit');
                    const fixed = btn.getAttribute('data-ai-fixed');
                    if (fixed) {
                        aiEditGraph(cid, fixed);
                    } else {
                        const inputEl = document.getElementById(btn.getAttribute('data-ai-input'));
                        const prefix = btn.getAttribute('data-ai-prefix') || '';
                        aiEditGraph(cid, prefix + (inputEl ? inputEl.value : ''));
                    }
                });
            });
            popup.style.display = 'block';
            popup.style.left = Math.min(x, popup.parentElement.clientWidth - 200) + 'px';
            popup.style.top = Math.min(y, popup.parentElement.clientHeight - 150) + 'px';
        }

        function filterCanvasGroup(containerId, groupName) {
            const container = document.getElementById(containerId);
            if (!container || !container._canvasData) return;
            const {edgeElements, nodeGroup} = container._canvasData;
            filterMermaidNodes(nodeGroup, groupName);
            filterMermaidEdges(edgeElements, groupName);
        }

        function filterMermaidNodes(nodeGroup, groupName) {
            nodeGroup.selectAll('g').each(function() {
                const el = diagramD3().select(this);
                const group = el.attr('data-group');
                const show = groupName === 'all' || group === groupName;
                el.style('opacity', show ? 1 : 0.08);
                el.style('pointer-events', show ? 'all' : 'none');
            });
        }

        function filterMermaidEdges(edgeElements, groupName) {
            edgeElements.forEach(({line, labelEl, link}) => {
                const opacity = mermaidEdgeInGroup(link, groupName) ? 1 : 0.05;
                line.style('opacity', opacity);
                if (labelEl) labelEl.style('opacity', opacity);
            });
        }

        function mermaidEdgeInGroup(link, groupName) {
            if (groupName === 'all') return true;
            return (link.srcNode?.group || '') === groupName || (link.tgtNode?.group || '') === groupName;
        }

        function aiEditGraph(containerId, instruction) {
            const container = document.getElementById(containerId);
            if (!container) return;
            const source = container.getAttribute('data-source');
            // Close popup
            container.querySelector('.canvas-popup').style.display = 'none';
            // Send mermaid source + instruction to AI
            sendToSwift('generateGraph', {
                type: 'edit',
                editInstruction: instruction,
                currentMermaid: source
            });
        }

        // Sentinel: posted only if execution reached the very end of the inline
        // <script> block. If init-checkpoint appears in diag but this end-checkpoint
        // does not, the script aborted somewhere in between.
        try {
            sendToSwift('jsError', {
                where: 'end-checkpoint',
                message: 'reached end of <script> block — typeof loadInsightSkeleton=' + (typeof window.loadInsightSkeleton)
                    + ' updateInsightSection=' + (typeof window.updateInsightSection)
                    + ' setInsightStatus=' + (typeof window.setInsightStatus),
                source: '', lineno: 0, colno: 0, stack: ''
            });
        } catch (error) {
            console.warn('[diagram] the end-checkpoint diagnostic was not sent:', error.name);
        }
