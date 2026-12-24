        // X-Ray tab: the words drawn for a node (kind, description, the Book's texts) and whether an overlay or a change is shown.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                currentFilter, isAIFilter, isBook, isSearch, ui
            } = A;
            Object.assign(A, {
                bookText, changeShown, kindLabel, nodeDescription, overlayApplies, undescribedChapters
            });

            const codeViews = { code: 1, modules: 1, logical: 1, pr: 1 };
            A.codeViews = codeViews;

            const bookKinds = { root: 'book', dir: 'part', doc: 'chapter', entity: 'item' };
            function kindLabel(node) {
                if (isBook() && bookKinds[node.kind]) return bookKinds[node.kind];
                return node.kind === 'moduleRef' ? 'module' : node.kind;
            }
            /** The first sentence of a summary, cut to `max` characters, for a node label. */
            function firstSentence(text, max) {
                const m = /^[\s\S]*?[.!?](?=\s|$)/.exec(text || '');
                let out = (m ? m[0] : text || '').replace(/\s+/g, ' ').trim();
                if (out.length > max) out = out.slice(0, max - 1).replace(/\s+\S*$/, '') + '…';
                return out;
            }
            /** Chapters the AI has not annotated yet (their texts are the documents' first paragraphs). */
            function undescribedChapters(view) {
                return view.nodes.filter(function(n) { return n.kind === 'doc' && !n.summarySignature; });
            }
            /** The Book's texts for documents drawn in other views: chapter by path, section by
             *  path and start line (the Logical view's local outline lists the same headings). */
            function bookIndex() {
                const snap = ui.payload && ui.payload.snapshot;
                if (!snap) return null;
                if (ui.bookIndexFor === snap) return ui.bookIndex;
                const book = snap.views.find(function(v) { return v.id === 'docs'; });
                const index = { chapters: new Map(), sections: new Map() };
                (book ? book.nodes : []).forEach(function(n) {
                    if (n.kind === 'doc' && n.path) index.chapters.set(n.path, n);
                    else if (n.kind === 'section' && n.path && n.line) index.sections.set(n.path + ':' + n.line, n);
                });
                ui.bookIndexFor = snap; ui.bookIndex = index;
                return index;
            }
            /** Parts of a change, and the layer captions of the Code view, say nothing under their names. */
            function isUndescribed(node) {
                return !node || node.kind === 'change' || node.kind === 'changePart' || (ui.view === 'code' && node.kind === 'layer');
            }
            /** The text drawn under a node's name: its own description, else what the Book says
             *  about the document or section it stands for. Whole, so a box tells what the thing
             *  is; cut only when very long. */
            function nodeDescription(node) {
                if (isUndescribed(node)) return null;
                const book = bookText(node);
                const text = node.summary || (book && book.summary);
                if (!text) return null;
                let out = String(text).replace(/\s+/g, ' ').trim();
                if (out.length > 240) out = out.slice(0, 239).replace(/\s+\S*$/, '') + '…';
                return out || null;
            }
            function bookEntry(index, node) {
                if (node.kind === 'file' || node.kind === 'doc') return index.chapters.get(node.path) || null;
                if (node.kind === 'entity' && node.line) return index.sections.get(node.path + ':' + node.line) || null;
                return null;
            }
            /** What the Book says about a node of another view: a document's chapter, or the
             *  section an outline item stands for. */
            function bookText(node) {
                if (isBook() || !node || !node.path) return null;
                const index = bookIndex(); if (!index) return null;
                return bookEntry(index, node);
            }
            function overlayApplies() {
                if (ui.overlay === 'none') return false;
                // The ⚡ search also marks deployment nodes.
                if (ui.view === 'deployment') return isSearch(currentFilter());
                if (codeViews[ui.view]) return true;
                return ui.view === 'docs' && (isAIFilter() || ui.overlay === 'size' || ui.overlay === 'freshness');
            }

            /** A change is on screen: the PR X-Ray tab (either map), or the Pull request overlay of the project X-Ray. */
            function changeShown() {
                return ui.view === 'pr' || ui.prTab || (overlayApplies() && ui.overlay === 'pr');
            }
        })(window['MVArchitecture']);
