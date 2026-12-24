        // X-Ray tab: the AI filters (Importance and the user's own), hidden tags, and the ratings asked from the AI.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                descendantsFiles, isBook, post, ui
            } = A;
            Object.assign(A, {
                aiFilters, bookColor, bookImportance, currentFilter, hiddenTags, isAIFilter, isHidden, isSearch,
                levelColor, levelRank, ratingOf, requestRatings
            });

            // AI filters: Importance (built in) and the user's own criteria.
            const IMPORTANCE = { id: 'importance', name: 'Importance', levels: ['critical', 'high', 'normal', 'low'] };
            A.IMPORTANCE = IMPORTANCE;
            function aiFilters() { return [IMPORTANCE].concat((ui.payload && ui.payload.filters) || []); }
            function isAIFilter() { return ui.overlay.indexOf('ai:') === 0; }
            function currentFilter() {
                if (!isAIFilter()) return null;
                const id = ui.overlay.slice(3);
                return aiFilters().find(function(f) { return f.id === id; }) || null;
            }
            /** 0 = weakest … levels-1 = strongest. */
            function levelRank(filter, level) { const i = filter.levels.indexOf(level); return i < 0 ? -1 : filter.levels.length - 1 - i; }
            /** The ⚡ quick filter is a search: only what matters is marked, in red. */
            function isSearch(filter) { return !!filter && filter.id.indexOf('tmp-') === 0; }
            function levelColor(filter, rank, c) {
                if (rank < 0) return null;
                const top = filter.levels.length - 1;
                if (isSearch(filter)) return rank === top ? '#e5484d' : null;
                // Weakest → strongest along one ramp; the weakest relevance ("none") stays uncoloured.
                if (filter.id === 'importance') return [c.mute, c.info, c.warn, c.bad][rank];
                if (rank === 0) return null;
                // Relevance: cold → hot in distinct hues (cyan, amber, magenta), spread over the levels.
                const hot = ['#3fb8d0', '#e2a93b', '#e0457b'];
                return hot[Math.round((rank - 1) / Math.max(1, top - 1) * (hot.length - 1))];
            }

            // --------------------------------------------------------------- tags

            /** Effective tags of a node: its own, or the nearest ancestor's. */
            function tagsOf(node, idx) {
                let cur = node;
                while (cur) { if (cur.tags && cur.tags.length) return cur.tags; cur = cur.parent != null ? idx.byId.get(cur.parent) : null; }
                return [];
            }
            const noTags = new Set();
            // The PR X-Ray has no "hide tests" menu: what was hidden in the project's X-Ray does not hide parts of a change.
            function hiddenTags() { return ui.view === 'code' ? ui.codeHidden : ui.prTab ? noTags : ui.hidden; }
            function isHidden(node, idx) {
                const hidden = hiddenTags();
                if (!hidden.size || node.kind === 'root') return false;
                if (tagsOf(node, idx).some(function(t) { return hidden.has(t); })) return true;
                // A container whose files are all hidden goes too (no empty "Tests" box).
                const kids = idx.children.get(node.id) || [];
                if (!kids.length) return false;
                const files = descendantsFiles(node.id, idx, []).map(function(id) { return idx.byId.get(id); })
                    .filter(function(n) { return n && (n.kind === 'file' || n.kind === 'doc'); });
                return files.length > 0 && files.every(function(f) { return tagsOf(f, idx).some(function(t) { return hidden.has(t); }); });
            }

            // ------------------------------------------------------------ ratings

            // Importance is rated by the AI (ArchitectureStore.rateImportance) and stored
            // per path, component or document section.

            function importanceKey(node) {
                if (!node) return null;
                if (node.kind === 'component') return 'c:' + node.id.replace(/^l:c:/, '');
                if (node.kind === 'section') return node.id;
                // A file's contents are not rated on their own.
                if (['collection', 'group', 'entity', 'change', 'changePart'].indexOf(node.kind) >= 0) return null;
                if (node.path != null && node.kind !== 'root') return 'p:' + node.path;
                return null;
            }

            function ownImportance(node, table) {
                const key = importanceKey(node);
                const rating = key ? table[key] : null;
                return rating ? levelRank(IMPORTANCE, rating.level) : -1;
            }
            /** The strongest rating anywhere inside a node, -1 when nothing is rated; stops at the top level. */
            function strongestImportanceBelow(node, idx, table) {
                let best = -1;
                (function walk(id) {
                    (idx.children.get(id) || []).forEach(function(k) {
                        const r = ownImportance(idx.byId.get(k), table); if (r > best) best = r;
                        if (best < IMPORTANCE.levels.length - 1) walk(k);
                    });
                })(node.id);
                return best;
            }
            /** The Book with no overlay chosen is coloured by importance all the same: the AI's
             *  rating of a chapter or section (written while annotating), a container by the
             *  strongest rating inside it. Null when nothing below is rated. */
            function bookImportance(node, idx) {
                if (!isBook() || ui.overlay !== 'none' || !node) return null;
                const table = ((ui.payload.snapshot && ui.payload.snapshot.ratings) || {}).importance || {};
                let best = ownImportance(node, table);
                if (best < 0) best = strongestImportanceBelow(node, idx, table);
                return best < 0 ? null : best;
            }
            function bookColor(rank, c) { return rank == null ? null : [c.mute, c.info, c.warn, c.bad][rank]; }

            function allRatings() { return (ui.payload.snapshot && ui.payload.snapshot.ratings) || {}; }

            /** A deployment node the AI named, or one running code that matters. */
            function deploymentRating(node, table) {
                if (node.kind !== 'moduleRef') return table['dep:' + node.id.replace(/^p:/, '')] || null;
                const base = node.path || '';
                const hit = Object.keys(table).find(function(k) {
                    return k.indexOf('p:') === 0 && table[k].level === 'strong' && (k === 'p:' + base || k.indexOf('p:' + base + '/') === 0);
                });
                return hit ? { level: 'strong', reason: 'Runs ' + hit.slice(2), provisional: !!table[hit].provisional } : null;
            }

            function ratingOf(node) {
                const filter = currentFilter(); if (!filter) return null;
                const table = allRatings()[filter.id] || {};
                if (ui.view === 'deployment' && node) return deploymentRating(node, table);
                const key = importanceKey(node);
                return key ? table[key] : null;
            }

            /** A topic filter is searched once over the whole project. */
            function requestSearch(filter) {
                const key = 'search|' + filter.id;
                if (!allRatings()[filter.id] && !ui.ratingRequested.has(key)) { ui.ratingRequested.add(key); post('filterSearch', { filter: filter.id }); }
            }

            function requestImportance(filter, parentId, idx) {
                const key = filter.id + '|' + ui.view + '|' + parentId;
                if (ui.ratingRequested.has(key)) return;
                const kids = (idx.children.get(parentId) || []).map(function(id) { return idx.byId.get(id); })
                    .filter(function(n) { return n && importanceKey(n); });
                if (!kids.length || kids.every(function(n) { return ratingOf(n); })) return;
                ui.ratingRequested.add(key);
                post('rateImportance', { view: ui.view, parent: parentId, filter: filter.id });
            }

            /** Ask the AI to rate the children of every drawn container that has none rated yet. */
            function requestRatings(idx, drawn) {
                const filter = currentFilter(); if (!filter) return;
                // Topic filters are searched over the whole project at once (keywords, then the
                // AI's check); only Importance is rated per container as you zoom in.
                if (filter.id !== 'importance') {
                    requestSearch(filter);
                    return;
                }
                const parents = new Set();
                drawn.forEach(function(n) { if (n.parent != null) parents.add(n.parent); });
                parents.forEach(function(parentId) { requestImportance(filter, parentId, idx); });
            }
        })(window['MVArchitecture']);
