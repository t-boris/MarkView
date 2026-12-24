        // ============================================================================
        // Code viewer: formatted Markdown with the same interface as the CodeMirror viewer, so the
        // margin notes work unchanged. Blocks carry their source line (`data-line`, from markdown-it's
        // token map), which is how a section's lines find their place in the formatted text.
        // ============================================================================
        (function(page) {

            // `view` is {scroller, body, blocks: [{line, el}] by source line, listeners}.
            function notify(view) {
                view.listeners.forEach(function(fn) { fn(); });
            }

            function measure(view) {
                view.blocks = Array.from(view.body.querySelectorAll('[data-line]'))
                    .map(function(el) { return { line: +el.getAttribute('data-line'), el: el }; })
                    .sort(function(a, b) { return a.line - b.line; });
            }

            function top(view, el) {
                return el.getBoundingClientRect().top - view.scroller.getBoundingClientRect().top + view.scroller.scrollTop;
            }

            function lineTop(view, n) {
                const blocks = view.blocks;
                let best = null;
                for (let i = 0; i < blocks.length && blocks[i].line <= n; i++) best = blocks[i];
                return best ? top(view, best.el) : 0;
            }

            function lineBottom(view, n) {
                const next = view.blocks.find(function(b) { return b.line > n; });
                return next ? top(view, next.el) : view.scroller.scrollHeight;
            }

            // The rendered text, each block marked with its line in the file; the source where it cannot be rendered.
            function renderedHTML(source, offset) {
                try {
                    const tokens = md.parse(source, {});
                    tokens.forEach(function(t) {
                        if (t.map && t.block && t.nesting >= 0) t.attrSet('data-line', String(t.map[0] + 1 + offset));
                    });
                    const renderedCodeMD = md.renderer.render(tokens, md.options, {});
                    return (typeof page.win.sanitizeMarkdownHTML === 'function')
                        ? page.win.sanitizeMarkdownHTML(renderedCodeMD)
                        : '<pre class="sanitization-error">' + page.win.mvKit.escapeHtml(source) + '</pre>';
                } catch (e) {
                    console.warn('[code] the document is shown as source: Markdown rendering failed:', e.name);
                    return '<pre>' + page.win.mvKit.escapeHtml(source) + '</pre>';
                }
            }

            // Front matter is not shown; the lines after it keep their numbers in the file.
            function setDoc(view, text) {
                const fm = text.match(/^---\r?\n[\s\S]*?\r?\n---\r?\n/);
                const offset = fm ? fm[0].split('\n').length - 1 : 0;
                const source = fm ? text.slice(fm[0].length) : text;
                view.body.innerHTML = renderedHTML(source, offset);
                // Its pictures come from the app at markview-doc: addresses, like the document view
                page.win.MarkViewDocumentFiles.resolvePictures(view.body, state.documentBaseURL);
                view.scroller.scrollTop = 0;
                measure(view);
                notify(view);
            }

            function flash(el) {
                el.classList.add('md-flash');
                setTimeout(function() { el.classList.remove('md-flash'); }, 1600);
            }

            function gotoLine(view, start, end) {
                view.scroller.scrollTop = Math.max(0, lineTop(view, start) - 24);
                view.blocks.forEach(function(b) {
                    if (b.line >= start && b.line <= (end || start)) flash(b.el);
                });
            }

            function createView(host) {
                const scroller = page.element('div', 'md-viewer');
                const body = page.element('div', 'markdown-body md-viewer-body');
                scroller.appendChild(body);
                host.appendChild(scroller);
                const view = { scroller: scroller, body: body, blocks: [], listeners: [] };
                scroller.addEventListener('scroll', function() { notify(view); }, { passive: true });
                if (page.win.ResizeObserver) new ResizeObserver(function() { notify(view); }).observe(scroller);
                return view;
            }

            function geometry(view) {
                return { height: view.scroller.scrollHeight, scrollTop: view.scroller.scrollTop,
                         lineTop: function(n) { return lineTop(view, n); }, lineBottom: function(n) { return lineBottom(view, n); } };
            }

            function lineCount(view) {
                return view.blocks.length ? view.blocks[view.blocks.length - 1].line : 1;
            }

            function refresh(view) {
                measure(view);
                notify(view);
            }

            /** Scale the whole text, images included, so "Fit file" really fits. */
            function setScale(view, scale) {
                view.body.style.zoom = String(scale);
                refresh(view);
            }

            function fitScale(view, scale) {
                return scale * Math.max(0.01, (view.scroller.clientHeight - 20) / Math.max(1, view.scroller.scrollHeight));
            }

            page.createMarkdownViewer = function(host) {
                const view = createView(host);
                return {
                    kind: 'markdown',
                    element: view.scroller,
                    scrollerEl: function() { return view.scroller; },
                    setDoc: function(text) { setDoc(view, text); },
                    setTheme: function() {},
                    onLayout: function(fn) { view.listeners.push(fn); },
                    refresh: function() { refresh(view); },
                    setScale: function(scale) { setScale(view, scale); },
                    fitScale: function(scale) { return fitScale(view, scale); },
                    viewportHeight: function() { return view.scroller.clientHeight; },
                    lineCount: function() { return lineCount(view); },
                    geometry: function() { return geometry(view); },
                    gotoLine: function(start, end) { gotoLine(view, start, end); },
                    openSearch: function() {},
                };
            };
        })(mvCodePage);
