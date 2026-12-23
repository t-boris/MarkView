        // ============================================================================
        // JSON CANVAS SUPPORT (.canvas — jsoncanvas.org spec 1.0)
        // Read-only viewer: pan, zoom, node selection, properties panel.
        // Renders inside DOM.rendered via the structured-content pipeline
        // (setStructuredContent → switchToStructuredView → renderStructuredContent).
        // ============================================================================

        function canvasEscape(value) {
            return /** @type {any} */ (window).mvKit.escapeHtml(value);
        }

        // Obsidian preset palette (color "1".."6"); hex values pass through.
        const CANVAS_PRESET_COLORS = {
            '1': '#fb464c', '2': '#e9973f', '3': '#e0de71',
            '4': '#44cf6e', '5': '#53dfdd', '6': '#a882ff'
        };

        const cv = {
            nodes: [],          // parsed nodes (spec order preserved)
            edges: [],
            nodeById: new Map(),
            tx: 0, ty: 0, scale: 1,
            minScale: 0.05, maxScale: 4,
            selectedId: null,   // node or edge id
            pan: null,          // active drag-pan state {x, y, tx, ty}
            viewport: null, world: null, svg: null, propsPanel: null, zoomLabel: null
        };

        // A colour comes from the .canvas file and ends up in style properties and in the style attribute of the properties
        // panel, so only a preset, a hex colour, rgb()/hsl() with plain numbers or a colour keyword the browser knows passes (FU-25).
        const CANVAS_COLOR_SHAPE = /^(?:#[0-9a-f]{3,8}|(?:rgb|hsl)a?\(\s*[\w.%\s,\/-]+\)|[a-z]{3,30})$/i;
        function canvasColor(color, fallback) {
            if (!color) return fallback;
            const value = String(CANVAS_PRESET_COLORS[color] || color).trim();
            return CANVAS_COLOR_SHAPE.test(value) && CSS.supports('color', value) ? value : fallback;
        }

        window.renderCanvasView = function() {
            document.body.classList.add('canvas-mode');
            let data;
            try {
                data = JSON.parse(state.markdown);
                if (!data || typeof data !== 'object') throw new Error('Root is not an object');
            } catch (e) {
                window.leaveCanvasView(); // restore normal padding/scroll for the error view
                DOM.rendered.innerHTML = '<div class="struct-error">Canvas Parse Error: ' + canvasEscape(e.message) + '</div>'
                    + '<pre class="language-json" style="padding:12px;margin:0;overflow:auto;"><code>'
                    + canvasEscape(state.markdown) + '</code></pre>';
                return;
            }
            cv.nodes = Array.isArray(data.nodes) ? data.nodes.filter(n => n && n.id != null) : [];
            cv.edges = Array.isArray(data.edges) ? data.edges.filter(e => e && e.id != null) : [];
            cv.nodeById = new Map(cv.nodes.map(n => [String(n.id), n]));
            cv.selectedId = null;
            buildCanvasDOM();
            canvasZoomFit();
            sendCanvasHeadings();
        };

        window.leaveCanvasView = function() {
            document.body.classList.remove('canvas-mode');
        };

        // Cleanup when Swift loads a markdown file into the editor: setContent is the
        // markdown entry point, so restore markdown fileType + editability (they are
        // left stale by the structured/canvas pipeline otherwise).
        const _cvOrigSetContent = window.setContent;
        window.setContent = function(markdown) {
            window.leaveCanvasView();
            state.fileType = 'markdown';
            DOM.rendered.contentEditable = 'true';
            _cvOrigSetContent(markdown);
        };

        // TOC clicks: pan/zoom to the node when a canvas is active.
        const _cvOrigScrollToHeading = window.scrollToHeading;
        window.scrollToHeading = function(id) {
            if (state.fileType === 'canvas' && typeof id === 'string' && id.indexOf('cv-') === 0) {
                canvasFocusNode(id.slice(3));
                return;
            }
            if (_cvOrigScrollToHeading) _cvOrigScrollToHeading(id);
        };

        // --- DOM construction -------------------------------------------------

        function buildCanvasDOM() {
            DOM.rendered.innerHTML = '';
            const viewport = document.createElement('div');
            viewport.className = 'canvas-viewport';

            const toolbar = document.createElement('div');
            toolbar.className = 'canvas-toolbar';
            toolbar.innerHTML =
                '<button data-act="fit" title="Zoom to fit (double-click background)">Fit</button>'
                + '<button data-act="100" title="Actual size">100%</button>'
                + '<button data-act="out" title="Zoom out">−</button>'
                + '<span class="canvas-zoom-label">100%</span>'
                + '<button data-act="in" title="Zoom in">+</button>'
                + '<span class="canvas-stats">' + cv.nodes.length + ' nodes · ' + cv.edges.length + ' edges</span>'
                + '<span class="spacer"></span>'
                + '<button data-act="source" title="Show raw JSON">Source ↗</button>';
            toolbar.addEventListener('click', ev => {
                const act = ev.target.getAttribute && ev.target.getAttribute('data-act');
                if (!act) return;
                if (act === 'fit') canvasZoomFit();
                else if (act === '100') canvasSetZoom(1);
                else if (act === 'out') canvasZoomBy(1 / 1.25);
                else if (act === 'in') canvasZoomBy(1.25);
                else if (act === 'source') window.toggleStructMode();
            });

            const world = document.createElement('div');
            world.className = 'canvas-world';

            const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
            svg.setAttribute('class', 'canvas-edges');
            svg.setAttribute('width', '1');
            svg.setAttribute('height', '1');
            world.appendChild(svg);

            // Groups behind everything, larger groups further back.
            const groups = cv.nodes.filter(n => n.type === 'group')
                .sort((a, b) => (b.width * b.height) - (a.width * a.height));
            const others = cv.nodes.filter(n => n.type !== 'group');
            groups.concat(others).forEach(n => world.appendChild(buildCanvasNode(n)));

            cv.edges.forEach(e => drawCanvasEdge(svg, e));

            const props = document.createElement('div');
            props.className = 'canvas-props';
            props.style.display = 'none';

            viewport.appendChild(world);
            viewport.appendChild(toolbar);
            viewport.appendChild(props);
            DOM.rendered.appendChild(viewport);

            cv.viewport = viewport;
            cv.world = world;
            cv.svg = svg;
            cv.propsPanel = props;
            cv.zoomLabel = toolbar.querySelector('.canvas-zoom-label');

            wireCanvasInteractions();
        }

        function buildCanvasNode(n) {
            const el = createCanvasNodeElement(n);
            if (n.type === 'group') fillCanvasGroupNode(el, n);
            else if (n.type === 'text') fillCanvasTextNode(el, n);
            else if (n.type === 'file') fillCanvasFileNode(el, n);
            else if (n.type === 'link') fillCanvasLinkNode(el, n);
            return el;
        }

        function createCanvasNodeElement(n) {
            const el = document.createElement('div');
            el.className = 'canvas-node canvas-node-' + (n.type || 'text');
            el.setAttribute('data-node-id', String(n.id));
            placeCanvasNode(el, n);
            const color = canvasColor(n.color, '');
            if (color) {
                el.style.borderColor = color;
                el.style.setProperty('--cv-node-color', color);
            }
            return el;
        }

        function placeCanvasNode(el, n) {
            const r = canvasNodeRect(n);
            el.style.left = r.x + 'px';
            el.style.top = r.y + 'px';
            el.style.width = r.w + 'px';
            el.style.height = r.h + 'px';
        }

        // The spec's position and size, with 0 for anything the file leaves out.
        function canvasNodeRect(n) {
            return { x: n.x || 0, y: n.y || 0, w: n.width || 0, h: n.height || 0 };
        }

        function fillCanvasGroupNode(el, n) {
            const label = document.createElement('div');
            label.className = 'canvas-group-label';
            label.textContent = n.label || '';
            el.appendChild(label);
        }

        function fillCanvasTextNode(el, n) {
            const content = document.createElement('div');
            content.className = 'canvas-node-content markdown-body';
            content.innerHTML = canvasTextHTML(String(n.text || ''));
            el.appendChild(content);
        }

        // Rendered Markdown, or the escaped source where it cannot be rendered safely.
        function canvasTextHTML(text) {
            const escaped = canvasEscape(text);
            try {
                if (typeof md === 'undefined' || !md) return '<pre>' + escaped + '</pre>';
                const rendered = md.render(text);
                return (typeof window.sanitizeMarkdownHTML === 'function')
                    ? window.sanitizeMarkdownHTML(rendered)
                    : '<pre class="sanitization-error">' + escaped + '</pre>';
            } catch (e) {
                console.warn('[canvas] a text node is shown as source: Markdown rendering failed:', e.name);
                return '<pre>' + escaped + '</pre>';
            }
        }

        function canvasFileIcon(name) {
            const ext = (name.indexOf('.') >= 0 ? name.split('.').pop() : '').toLowerCase();
            if (['png','jpg','jpeg','gif','svg','webp','bmp'].includes(ext)) return '🖼';
            if (ext === 'canvas') return '🗺';
            return ext === 'pdf' ? '📕' : '📄';
        }

        function fillCanvasFileNode(el, n) {
            const path = String(n.file || '');
            const name = path.split('/').pop();
            el.innerHTML = '<div class="canvas-node-content canvas-file">'
                + '<div class="canvas-file-icon">' + canvasFileIcon(name) + '</div>'
                + '<div class="canvas-file-name">' + canvasEscape(name) + '</div>'
                + '<div class="canvas-file-path">' + canvasEscape(path) + (n.subpath ? canvasEscape(String(n.subpath)) : '') + '</div>'
                + '<div class="canvas-file-hint">double-click to open</div>'
                + '</div>';
            el.addEventListener('dblclick', ev => {
                ev.stopPropagation();
                sendToSwift('canvasOpenFile', { path: path });
            });
        }

        function fillCanvasLinkNode(el, n) {
            const url = String(n.url || '');
            el.innerHTML = '<div class="canvas-node-content canvas-link">'
                + '<div class="canvas-file-icon">🌐</div>'
                + '<div class="canvas-link-url">' + canvasEscape(url) + '</div>'
                + '<div class="canvas-file-hint">double-click to open</div>'
                + '</div>';
            el.addEventListener('dblclick', ev => {
                ev.stopPropagation();
                if (/^https?:\/\//i.test(url)) sendToSwift('linkClicked', { href: url });
            });
        }

        // --- Edges -------------------------------------------------------------

        function canvasAnchor(n, side) {
            const { x, y, w, h } = canvasNodeRect(n);
            switch (side) {
                case 'top':    return { x: x + w / 2, y: y,     dx: 0,  dy: -1 };
                case 'bottom': return { x: x + w / 2, y: y + h, dx: 0,  dy: 1 };
                case 'left':   return { x: x,         y: y + h / 2, dx: -1, dy: 0 };
                case 'right':  return { x: x + w,     y: y + h / 2, dx: 1,  dy: 0 };
            }
            return null;
        }

        function canvasNodeCenter(n) {
            const r = canvasNodeRect(n);
            return { x: r.x + r.w / 2, y: r.y + r.h / 2 };
        }

        // Pick the side facing the other node when the spec omits it.
        function canvasBestSide(from, to) {
            const a = canvasNodeCenter(from), b = canvasNodeCenter(to);
            const dx = b.x - a.x, dy = b.y - a.y;
            if (Math.abs(dx) > Math.abs(dy)) return dx > 0 ? 'right' : 'left';
            return dy > 0 ? 'bottom' : 'top';
        }

        // The anchors and Bezier control points of an edge, or null when it cannot be drawn.
        function canvasEdgeCurve(e) {
            const from = cv.nodeById.get(String(e.fromNode));
            const to = cv.nodeById.get(String(e.toNode));
            if (!from || !to) return null;
            const a = canvasAnchor(from, e.fromSide || canvasBestSide(from, to));
            const b = canvasAnchor(to, e.toSide || canvasBestSide(to, from));
            if (!a || !b) return null;

            const dist = Math.hypot(b.x - a.x, b.y - a.y);
            const k = Math.min(Math.max(dist * 0.35, 40), 220);
            const c1 = { x: a.x + a.dx * k, y: a.y + a.dy * k };
            const c2 = { x: b.x + b.dx * k, y: b.y + b.dy * k };
            return { a, c1, c2, b };
        }

        function canvasEdgePath(d, className) {
            const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
            path.setAttribute('d', d);
            path.setAttribute('class', className);
            return path;
        }

        function canvasEdgeLabel(text, curve) {
            const mid = canvasBezierPoint(curve.a, curve.c1, curve.c2, curve.b, 0.5);
            const label = document.createElementNS('http://www.w3.org/2000/svg', 'text');
            label.setAttribute('x', mid.x);
            label.setAttribute('y', mid.y);
            label.setAttribute('class', 'canvas-edge-label');
            label.textContent = String(text);
            return label;
        }

        function drawCanvasEdge(svg, e) {
            const curve = canvasEdgeCurve(e);
            if (!curve) return;
            const { a, c1, c2, b } = curve;
            const color = canvasColor(e.color, 'var(--cv-edge-color)');

            const g = document.createElementNS('http://www.w3.org/2000/svg', 'g');
            g.setAttribute('class', 'canvas-edge');
            g.setAttribute('data-edge-id', String(e.id));

            const d = 'M' + a.x + ',' + a.y + ' C' + c1.x + ',' + c1.y + ' ' + c2.x + ',' + c2.y + ' ' + b.x + ',' + b.y;
            const hit = canvasEdgePath(d, 'canvas-edge-hit');   // fat invisible hit area
            const path = canvasEdgePath(d, 'canvas-edge-line');
            path.style.stroke = color;
            g.appendChild(hit);
            g.appendChild(path);
            appendCanvasArrowHeads(g, e, curve, color);
            if (e.label) g.appendChild(canvasEdgeLabel(e.label, curve));
            svg.appendChild(g);
        }

        // Arrowheads: toEnd defaults to 'arrow', fromEnd to 'none' (spec).
        function appendCanvasArrowHeads(g, e, curve, color) {
            if ((e.toEnd || 'arrow') === 'arrow') g.appendChild(canvasArrowHead(curve.b, curve.c2, color));
            if ((e.fromEnd || 'none') === 'arrow') g.appendChild(canvasArrowHead(curve.a, curve.c1, color));
        }

        function canvasBezierPoint(p0, p1, p2, p3, t) {
            const u = 1 - t;
            return {
                x: u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x,
                y: u*u*u*p0.y + 3*u*u*t*p1.y + 3*u*t*t*p2.y + t*t*t*p3.y
            };
        }

        function canvasArrowHead(tip, ctrl, color) {
            let dx = tip.x - ctrl.x, dy = tip.y - ctrl.y;
            const len = Math.hypot(dx, dy) || 1;
            dx /= len; dy /= len;
            const size = 10;
            const p1 = { x: tip.x - dx * size - dy * size * 0.5, y: tip.y - dy * size + dx * size * 0.5 };
            const p2 = { x: tip.x - dx * size + dy * size * 0.5, y: tip.y - dy * size - dx * size * 0.5 };
            const poly = document.createElementNS('http://www.w3.org/2000/svg', 'polygon');
            poly.setAttribute('points', tip.x + ',' + tip.y + ' ' + p1.x + ',' + p1.y + ' ' + p2.x + ',' + p2.y);
            poly.setAttribute('class', 'canvas-edge-arrow');
            poly.style.fill = color;
            return poly;
        }
