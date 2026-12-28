        // X-Ray tab: the view on screen, the views of a change (PR X-Ray), and the tree of a view (who is inside what).
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                ui
            } = A;
            Object.assign(A, {
                beginSnapshot, buildFullPRView, buildPRView, currentView, representedFiles, drawnNodes, fileKey, indexView, isBook,
                isTransparent, prDependencyEdges, representative
            });

            function currentView() {
                const snap = ui.payload && ui.payload.snapshot;
                if (!snap) return null;
                if (ui.view === 'pr') return ui.prView;
                const functional = ui.view === 'logical' && !ui.prTab && snap.views.find(v => v.id === 'functional');
                const stored = functional || snap.views.find(function(v) { return v.id === ui.view; }) || null;
                // The Deployment tab draws what the deployment model works out of the stored view, as the scene does.
                const view = stored && ui.view === 'deployment' && !ui.prTab ? A.deploymentDrawing(stored) : stored;
                // The PR X-Ray's full map: the X-Ray's own view, with the files the change removes added to it.
                const shown = view && ui.prFull && ui.prFull.id === view.id ? ui.prFull : view;
                // The Development view keeps what was removed since the session baseline where it was.
                return shown ? A.development.withGhosts(shown) : shown;
            }

            /** The Book view: the documents as parts, chapters and sections. */
            function isBook() { return ui.view === 'docs'; }
            /** Roots of kind "root" are never drawn; their children form the top level. */
            function isTransparent(node) { return node && node.kind === 'root' && node.parent == null; }

            // ------------------------------------------------------------ change views

            /** Links the change adds or removes, as edges between the given view's file ids. */
            function prDependencyEdges(prefix) {
                const pr = ui.payload && ui.payload.pr;
                return ((pr && pr.dependencies) || []).map(function(d) {
                    return { source: prefix + d.source, target: prefix + d.target, kind: d.change, weight: 1, label: d.change === 'added' ? 'new' : 'removed' };
                });
            }

            /** The view a change is drawn in (the Logical view, else Structure) and where its files go in it. */
            function changeBase(snap) {
                const logical = snap.views.find(function(v) { return v.id === 'logical'; });
                const base = logical || snap.views.find(function(v) { return v.id === 'modules'; });
                if (!base) return null;
                return { view: base, logical: !!logical, prefix: logical ? 'l:f:' : 'm:' };
            }

            function parentFolder(path) { return path.split('/').slice(0, -1).join('/'); }

            /** An explicit assignment of the changed file. */
            function assignedComponent(snap, path) {
                return (snap.overrides || {})[path] || ((snap.assignments || {})[path] || {}).component || null;
            }

            /** Logical view: the recorded file assignment, else the root. */
            function componentParent(snap, byId, path) {
                const comp = assignedComponent(snap, path);
                if (comp && byId.has('l:c:' + comp)) return 'l:c:' + comp;
                return byId.has('l:') ? 'l:' : null;
            }

            /** Structure view: the nearest folder above the file that is still drawn, else the root. */
            function folderParent(byId, path) {
                for (let folder = parentFolder(path); folder; folder = parentFolder(folder)) {
                    if (byId.has('m:' + folder)) return 'm:' + folder;
                }
                return byId.has('m:') ? 'm:' : null;
            }

            /** The node drawn for a changed file the X-Ray does not know. */
            function extraFileNode(id, parent, f) {
                return { id: id, parent: parent, kind: 'file', name: f.path.split('/').pop(), path: f.path,
                         loc: f.deleted ? f.deletions : f.additions, files: 1, removed: !!f.deleted,
                         summary: f.deleted ? 'Removed in this change' : 'New in this change' };
            }

            /** Files of the change the X-Ray has no node for: new ones, which the scan may not know yet, and
             *  removed ones, which the scan of the working copy cannot know. Use an exact file assignment for Logical or the nearest remaining
             *  folder for Structure. With no container at all it
             *  stands alone at the top. */
            function changeExtras(snap, pr, base) {
                const byId = new Map(base.view.nodes.map(function(n) { return [n.id, n]; }));
                const extra = [];
                pr.files.forEach(function(f) {
                    const id = base.prefix + f.path;
                    if (byId.has(id)) return;
                    const parent = base.logical ? componentParent(snap, byId, f.path) : folderParent(byId, f.path);
                    extra.push(extraFileNode(id, parent, f));
                });
                return extra;
            }

            function parentNode(node, byId) { return node.parent != null ? byId.get(node.parent) : null; }

            /** Keeps a node and everything above it, up to the first one already kept. */
            function keepWithAncestors(node, byId, keep) {
                for (let n = node; n && !keep.has(n.id); n = parentNode(n, byId)) keep.add(n.id);
            }

            /** Ids of the files the change touches, and of the targets of the links it adds or removes. */
            function changedIds(pr, prefix) {
                const changed = new Set(pr.files.map(function(f) { return prefix + f.path; }));
                (pr.dependencies || []).forEach(function(d) { changed.add(prefix + d.target); });
                return changed;
            }

            /** The PR X-Ray's focused map: only the parts of the structure the change touches — its files
             *  inside their components and subsystems — with existing links between them and
             *  the links the change adds (green) or removes (red, dashed). A file is the leaf:
             *  what changed inside it is shown when it is opened (the viewer's Pull request lens). */
            function buildPRView(snap, pr) {
                if (!snap || !pr) return null;
                const base = changeBase(snap);
                if (!base) return null;
                const prefix = base.prefix;
                const byId = new Map(base.view.nodes.map(function(n) { return [n.id, n]; }));
                const keep = new Set();
                const changed = changedIds(pr, prefix);
                changed.forEach(function(id) { keepWithAncestors(byId.get(id), byId, keep); });
                // The context of a file the X-Ray has no node for (removed, or new) is the container it belongs to.
                const extra = changeExtras(snap, pr, base);
                extra.forEach(function(node) {
                    keepWithAncestors(parentNode(node, byId), byId, keep);
                    keep.add(node.id);
                });
                const kept = function(e) { return keep.has(e.source) && keep.has(e.target); };
                const nodes = base.view.nodes.filter(function(n) { return keep.has(n.id); }).concat(extra);
                const edges = base.view.edges.filter(function(e) { return kept(e) && changed.has(e.source) && changed.has(e.target); })
                    .concat(prDependencyEdges(prefix).filter(kept));
                return { id: 'pr', nodes: nodes, edges: edges };
            }

            /** The PR X-Ray's full map: the whole X-Ray (the Logical view, else Structure) with the files the change
             *  removes or adds drawn in their containers, so that every changed file is a node as on the focused map. */
            function buildFullPRView(snap, pr) {
                if (!snap) return null;
                const base = changeBase(snap);
                if (!base) return null;
                if (!pr) return base.view;
                return { id: base.view.id, nodes: base.view.nodes.concat(changeExtras(snap, pr, base)), edges: base.view.edges };
            }

            // ------------------------------------------------------------------- tree

            let viewIndexes = new WeakMap();
            // A caller can update an existing tree in place and submit it again.
            function beginSnapshot() { viewIndexes = new WeakMap(); }

            /** Only a component with exactly one child, itself a component, is a redundant shell: the wrapper's id
             *  mapped to the node drawn in its place. */
            function promotedWrappers(view, source) {
                const promoted = new Map();
                const onlyChild = new Map();
                view.nodes.forEach(function(n) {
                    if (source.get(n.parent)?.kind === 'component') onlyChild.set(n.parent, onlyChild.has(n.parent) ? null : n);
                });
                onlyChild.forEach(function(child, parent) {
                    if (child?.kind === 'component') promoted.set(parent, child.id);
                });
                promoted.forEach(function(child, parent) {
                    while (promoted.has(child)) child = promoted.get(child);
                    promoted.set(parent, child);
                });
                return promoted;
            }

            /** The node under the parent it is drawn in, taking the role of a wrapper it replaces. */
            function liftedNode(n, source, promoted) {
                let parent = n.parent, role = n.role;
                while (promoted.has(parent)) {
                    const wrapper = source.get(parent);
                    role = role || wrapper.role;
                    parent = wrapper.parent;
                }
                return parent === n.parent ? n : Object.assign({}, n, { parent, role });
            }

            function indexView(view) {
                if (viewIndexes.has(view)) return viewIndexes.get(view);
                const source = new Map(view.nodes.map(function(n) { return [n.id, n]; }));
                const promoted = view.id === 'logical' ? promotedWrappers(view, source) : new Map();
                const byId = new Map(), children = new Map();
                view.nodes.forEach(function(n) {
                    if (promoted.has(n.id)) return;
                    const node = liftedNode(n, source, promoted), parent = node.parent;
                    byId.set(n.id, node);
                    if (parent != null && source.has(parent)) {
                        if (!children.has(parent)) children.set(parent, []);
                        children.get(parent).push(n.id);
                    }
                });
                const code = view.id === 'functional' && ui.payload?.snapshot?.views.find(v => v.id === 'code');
                const result = { byId, children, promoted, implementation: code ? indexView(code) : null };
                viewIndexes.set(view, result);
                return result;
            }

            /** Drawn node that stands in for `id`: walk down from the top while expanded. */
            function representative(id, idx, expanded) {
                const path = [];
                let cur = idx.byId.get(idx.promoted.get(id) || id);
                while (cur) { path.unshift(cur); cur = cur.parent != null ? idx.byId.get(cur.parent) : null; }
                for (let i = 0; i < path.length; i++) {
                    const n = path[i];
                    if (isTransparent(n)) continue;
                    if (!expanded.has(n.id) || !(idx.children.get(n.id) || []).length) return n.id;
                }
                return path.length ? path[path.length - 1].id : null;
            }

            function drawnNodes(idx, expanded) {
                const drawn = [];
                function visit(id) {
                    const node = idx.byId.get(id);
                    const kids = idx.children.get(id) || [];
                    if (isTransparent(node)) { kids.forEach(visit); return; }
                    drawn.push(node);
                    if (expanded.has(id)) kids.forEach(visit);
                }
                idx.byId.forEach(function(n) { if (n.parent == null || !idx.byId.has(n.parent)) visit(n.id); });
                return drawn;
            }

            /** A capability can have implementations on several levels and share them with other features.
             * Resolve links without introducing file nodes into the functional hierarchy. */
            function representedFiles(id, idx) {
                if (!idx.implementation) return descendantsFiles(id, idx, []).map(key => idx.byId.get(key));
                const code = idx.implementation.byId, files = new Set(), seen = new Set(), stack = [id];
                while (stack.length) {
                    const key = stack.pop();
                    if (seen.has(key)) continue;
                    seen.add(key);
                    const item = idx.byId.get(key);
                    for (const symbol of item?.implementations || []) {
                        const file = code.get('code:f:' + code.get(symbol)?.path);
                        if (file) files.add(file);
                    }
                    if (item?.reference) stack.push(item.reference);
                    for (const child of idx.children.get(key) || []) stack.push(child);
                }
                return Array.from(files);
            }

            function descendantsFiles(id, idx, out) {
                const kids = idx.children.get(id) || [];
                // A file (or a Book chapter) is a leaf here: its contents and changes are drawn
                // under it but belong to it.
                const node = idx.byId.get(id);
                if (!kids.length || (node && (node.kind === 'file' || node.kind === 'doc'))) { out.push(id); return out; }
                kids.forEach(function(k) { descendantsFiles(k, idx, out); });
                return out;
            }

            /** Metrics, coverage and changes are keyed by the Structure-view id of a file. */
            function fileKey(node) { return node && node.path != null ? 'm:' + node.path : null; }
        })(window['MVArchitecture']);
