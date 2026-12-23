        // ============================================================================
        // JSON CANVAS VIEW (markview-canvas.js builds it): pan and zoom, selection,
        // the properties panel and the headings for the table of contents.
        // ============================================================================

        // --- Pan / zoom ---------------------------------------------------------

        function canvasApplyTransform() {
            cv.world.style.transform = 'translate(' + cv.tx + 'px,' + cv.ty + 'px) scale(' + cv.scale + ')';
            if (cv.zoomLabel) cv.zoomLabel.textContent = Math.round(cv.scale * 100) + '%';
        }

        function canvasContentBounds() {
            if (!cv.nodes.length) return { x: 0, y: 0, w: 100, h: 100 };
            let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
            cv.nodes.forEach(n => {
                minX = Math.min(minX, n.x || 0);
                minY = Math.min(minY, n.y || 0);
                maxX = Math.max(maxX, (n.x || 0) + (n.width || 0));
                maxY = Math.max(maxY, (n.y || 0) + (n.height || 0));
            });
            return { x: minX, y: minY, w: Math.max(maxX - minX, 1), h: Math.max(maxY - minY, 1) };
        }

        function canvasZoomFit(retryCount) {
            const vp = cv.viewport.getBoundingClientRect();
            // The tab-restore path can render before WebKit lays the pane out;
            // a 0×0 viewport would clamp the fit to minScale (5%). Retry next frame.
            if ((vp.width < 40 || vp.height < 40) && (retryCount || 0) < 30) {
                requestAnimationFrame(() => canvasZoomFit((retryCount || 0) + 1));
                return;
            }
            const b = canvasContentBounds();
            const s = Math.min(Math.min(vp.width / b.w, vp.height / b.h) * 0.9, 1.5);
            cv.scale = Math.max(cv.minScale, Math.min(cv.maxScale, s));
            cv.tx = (vp.width - b.w * cv.scale) / 2 - b.x * cv.scale;
            cv.ty = (vp.height - b.h * cv.scale) / 2 - b.y * cv.scale;
            canvasApplyTransform();
        }

        function canvasSetZoom(s, pivot) {
            const vp = cv.viewport.getBoundingClientRect();
            const p = pivot || { x: vp.width / 2, y: vp.height / 2 };
            s = Math.max(cv.minScale, Math.min(cv.maxScale, s));
            const wx = (p.x - cv.tx) / cv.scale, wy = (p.y - cv.ty) / cv.scale;
            cv.scale = s;
            cv.tx = p.x - wx * s;
            cv.ty = p.y - wy * s;
            canvasApplyTransform();
        }

        function canvasZoomBy(factor, pivot) { canvasSetZoom(cv.scale * factor, pivot); }

        function canvasFocusNode(nodeId, zoom) {
            const n = cv.nodeById.get(String(nodeId));
            if (!n || !cv.viewport) return;
            const vp = cv.viewport.getBoundingClientRect();
            const s = zoom || Math.max(Math.min(cv.scale, 1), 0.5);
            cv.scale = Math.max(cv.minScale, Math.min(cv.maxScale, s));
            cv.tx = vp.width / 2 - ((n.x || 0) + (n.width || 0) / 2) * cv.scale;
            cv.ty = vp.height / 2 - ((n.y || 0) + (n.height || 0) / 2) * cv.scale;
            canvasApplyTransform();
            canvasSelect(String(nodeId), 'node');
        }

        // --- Interactions --------------------------------------------------------

        function wireCanvasInteractions() {
            const vpEl = cv.viewport;

            vpEl.addEventListener('wheel', ev => canvasWheel(vpEl, ev), { passive: false });
            vpEl.addEventListener('mousedown', ev => canvasPanStart(vpEl, ev));
            // Named handlers → addEventListener dedupes across re-renders (no leak).
            window.addEventListener('mousemove', canvasPanMove);
            window.addEventListener('mouseup', canvasPanEnd);
            vpEl.addEventListener('click', canvasClick);
            vpEl.addEventListener('dblclick', canvasDoubleClick);
            document.addEventListener('keydown', canvasKeyHandler);
        }

        function canvasWheel(vpEl, ev) {
            const zooming = ev.ctrlKey || ev.metaKey;
            // Let a selected node's overflowing content scroll natively.
            if (!zooming && canvasScrollsNatively(ev.target)) return;
            ev.preventDefault();
            const rect = vpEl.getBoundingClientRect();
            const pivot = { x: ev.clientX - rect.left, y: ev.clientY - rect.top };
            // Wheel = zoom around the cursor (pinch arrives as ctrlKey+wheel and
            // zooms too). Shift+wheel pans; dragging the background also pans.
            if (ev.shiftKey && !zooming) {
                cv.tx -= ev.deltaX;
                cv.ty -= ev.deltaY;
                canvasApplyTransform();
            } else {
                canvasZoomBy(Math.exp(-ev.deltaY * 0.01), pivot);
            }
        }

        function canvasScrollsNatively(target) {
            const scrollable = target.closest && target.closest('.canvas-node.selected .canvas-node-content');
            return !!scrollable && scrollable.scrollHeight > scrollable.clientHeight;
        }

        function canvasPanStart(vpEl, ev) {
            if (ev.target.closest('.canvas-toolbar, .canvas-props')) return;
            const onNode = ev.target.closest('.canvas-node, .canvas-edge');
            if (ev.button === 0 && onNode) return; // left-click on node = select, not pan
            if (ev.button !== 0 && ev.button !== 1) return;
            cv.pan = { x: ev.clientX, y: ev.clientY, tx: cv.tx, ty: cv.ty };
            vpEl.classList.add('panning');
            ev.preventDefault();
        }

        function canvasClick(ev) {
            if (ev.target.closest('.canvas-toolbar, .canvas-props')) return;
            const nodeEl = ev.target.closest('.canvas-node');
            const edgeEl = ev.target.closest('.canvas-edge');
            if (nodeEl) canvasSelect(nodeEl.getAttribute('data-node-id'), 'node');
            else if (edgeEl) canvasSelect(edgeEl.getAttribute('data-edge-id'), 'edge');
            else canvasSelect(null);
        }

        function canvasDoubleClick(ev) {
            if (ev.target.closest('.canvas-toolbar, .canvas-props')) return;
            const nodeEl = ev.target.closest('.canvas-node');
            if (!nodeEl) { canvasZoomFit(); return; }
            const n = cv.nodeById.get(nodeEl.getAttribute('data-node-id'));
            // file/link nodes own their dblclick (open); text/group zoom in
            if (n && (n.type === 'text' || n.type === 'group')) canvasFocusNode(n.id, 1);
        }

        function canvasPanMove(ev) {
            if (!cv.pan) return;
            cv.tx = cv.pan.tx + (ev.clientX - cv.pan.x);
            cv.ty = cv.pan.ty + (ev.clientY - cv.pan.y);
            canvasApplyTransform();
        }

        function canvasPanEnd() {
            if (!cv.pan) return;
            cv.pan = null;
            if (cv.viewport) cv.viewport.classList.remove('panning');
        }

        function canvasKeyHandler(ev) {
            if (state.fileType !== 'canvas' || state.mode !== 'structured') return;
            if (ev.key === 'Escape') canvasSelect(null);
        }

        // --- Selection + properties panel -----------------------------------------

        function canvasSelect(id, kind) {
            cv.selectedId = id;
            cv.viewport.querySelectorAll('.canvas-node.selected, .canvas-edge.selected')
                .forEach(el => el.classList.remove('selected'));
            if (!id) { cv.propsPanel.style.display = 'none'; return; }
            const sel = kind === 'node'
                ? cv.viewport.querySelector('.canvas-node[data-node-id="' + CSS.escape(id) + '"]')
                : cv.viewport.querySelector('.canvas-edge[data-edge-id="' + CSS.escape(id) + '"]');
            if (sel) sel.classList.add('selected');
            renderCanvasProps(id, kind);
        }

        function canvasPropRow(key, valueHtml) {
            return '<div class="canvas-prop"><span class="canvas-prop-key">' + key + '</span>'
                + '<span class="canvas-prop-value">' + valueHtml + '</span></div>';
        }

        function renderCanvasProps(id, kind) {
            const html = kind === 'node' ? canvasNodePropsHTML(id) : canvasEdgePropsHTML(id);
            if (html === null) return;
            cv.propsPanel.innerHTML = html;
            cv.propsPanel.style.display = 'block';
            const close = cv.propsPanel.querySelector('.canvas-props-close');
            if (close) close.addEventListener('click', () => canvasSelect(null));
        }

        function canvasPropsTitle(titleHtml) {
            return '<div class="canvas-props-title">' + titleHtml
                + '<button class="canvas-props-close" title="Close (Esc)">✕</button></div>';
        }

        function canvasTextRow(key, value) {
            return canvasPropRow(key, canvasEscape(String(value)));
        }

        // A row only for a value the file actually has.
        function canvasOptionalRow(key, value) {
            return value ? canvasTextRow(key, value) : '';
        }

        function canvasColorRow(color) {
            if (!color) return '';
            const c = canvasColor(color, '');
            return canvasPropRow('color', '<span class="canvas-swatch" style="background:' + canvasEscape(c) + '"></span>' + canvasEscape(String(color)));
        }

        function canvasNodePropsHTML(id) {
            const n = cv.nodeById.get(String(id));
            if (!n) return null;
            const r = canvasNodeRect(n);
            return canvasPropsTitle(canvasEscape(n.type || 'text') + ' node')
                + canvasTextRow('id', n.id)
                + canvasPropRow('x', String(r.x)) + canvasPropRow('y', String(r.y))
                + canvasPropRow('width', String(r.w)) + canvasPropRow('height', String(r.h))
                + canvasColorRow(n.color)
                + canvasNodeContentRows(n);
        }

        function canvasNodeContentRows(n) {
            if (n.type === 'file') return canvasTextRow('file', n.file || '') + canvasOptionalRow('subpath', n.subpath);
            if (n.type === 'link') return canvasTextRow('url', n.url || '');
            if (n.type === 'group') {
                return canvasOptionalRow('label', n.label) + canvasOptionalRow('background', n.background)
                    + canvasOptionalRow('bg style', n.backgroundStyle);
            }
            if (n.type !== 'text' && n.text == null) return '';
            const text = String(n.text || '');
            return canvasPropRow('length', text.length + ' chars')
                + '<div class="canvas-prop-block"><pre>' + canvasEscape(text) + '</pre></div>';
        }

        // One end of an edge: the node's title (or its id) and the side the file names.
        function canvasEdgeEndRow(key, nodeId, side) {
            const title = canvasNodeTitle(cv.nodeById.get(String(nodeId))) || String(nodeId);
            return canvasPropRow(key, canvasEscape(title) + (side ? ' · ' + canvasEscape(side) : ''));
        }

        function canvasEdgePropsHTML(id) {
            const e = cv.edges.find(x => String(x.id) === String(id));
            if (!e) return null;
            return canvasPropsTitle('edge')
                + canvasTextRow('id', e.id)
                + canvasEdgeEndRow('from', e.fromNode, e.fromSide)
                + canvasEdgeEndRow('to', e.toNode, e.toSide)
                + canvasTextRow('ends', (e.fromEnd || 'none') + ' → ' + (e.toEnd || 'arrow'))
                + canvasOptionalRow('label', e.label)
                + canvasColorRow(e.color);
        }

        // --- TOC integration -------------------------------------------------------

        function canvasNodeTitle(n) {
            if (!n) return '';
            if (n.type === 'group') return n.label || 'Group';
            if (n.type === 'file') return String(n.file || '').split('/').pop();
            if (n.type === 'link') return String(n.url || '');
            const text = String(n.text || '').trim();
            const firstLine = text.split('\n')[0].replace(/^#+\s*/, '').replace(/[*_`~]/g, '');
            return firstLine.slice(0, 60) || 'Text';
        }

        function canvasNodeInGroup(n, groups) {
            const cx = (n.x || 0) + (n.width || 0) / 2, cy = (n.y || 0) + (n.height || 0) / 2;
            return groups.some(g => cx >= g.x && cx <= g.x + g.width && cy >= g.y && cy <= g.y + g.height);
        }

        function sendCanvasHeadings() {
            const groups = cv.nodes.filter(n => n.type === 'group');
            const headings = cv.nodes.map(n => ({
                id: 'cv-' + String(n.id),
                level: n.type === 'group' ? 1 : (canvasNodeInGroup(n, groups) ? 2 : 1),
                text: canvasNodeTitle(n)
            }));
            sendToSwift('headingsUpdated', headings);
        }
