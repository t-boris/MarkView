        // X-Ray tab: the facts an overlay shows for a node, what a change did to it, and the colour scales.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                changeShown, currentFilter, descendantsFiles, fileKey, isSearch, levelColor, levelRank, overlayApplies, ratingOf, ui
            } = A;
            Object.assign(A, {
                changeFacts, isPart, overlayColor, overlayFlag, overlayInfo, prByNode, scales
            });

            function rgb(hex) {
                const h = hex.replace('#', '');
                return [parseInt(h.slice(0, 2), 16), parseInt(h.slice(2, 4), 16), parseInt(h.slice(4, 6), 16)];
            }
            /** Colour between `a` and `b` (hex) at `t` ∈ [0, 1]. */
            function mix(a, b, t) {
                const x = rgb(a), y = rgb(b);
                return '#' + x.map(function(v, i) {
                    return Math.round(v + (y[i] - v) * Math.max(0, Math.min(1, t))).toString(16).padStart(2, '0');
                }).join('');
            }

            /** Numeric overlays: colour runs smoothly through `stops` ([value, label, colour]). */
            function scales(c) {
                return {
                    complexity: { title: 'Most complex function (McCabe)', note: 'A folder shows its worst file',
                                  stops: [[1, '1', c.ok], [10, '10', c.ok], [15, '15', c.warn], [25, '25+', c.bad]] },
                    bugs: { title: 'Bug-fix commits in the worst file', note: 'From git history',
                            stops: [[0, '0', c.ok], [1, '1', c.ok], [3, '3', c.warn], [8, '8+', c.bad]] },
                    tests: { title: 'Tested share of source files', note: 'Line coverage when a report exists',
                             stops: [[0, '0%', c.bad], [35, '35%', c.warn], [70, '70%', c.ok], [100, '100%', c.ok]] },
                    coverage: { title: 'Documented share', note: 'Docs older than the code count half',
                                stops: [[0, '0%', c.bad], [35, '35%', c.warn], [70, '70%', c.ok], [100, '100%', c.ok]] },
                    freshness: { title: 'Last change', note: 'Newest file in a folder',
                                 stops: [[0, 'today', c.accent], [30, '1 mo', c.info], [180, '6 mo', c.ok], [730, '2 y', c.warn], [1460, '4 y+', c.mute]] },
                };
            }
            function scaleColor(scale, value) {
                const st = scale.stops;
                if (value <= st[0][0]) return st[0][2];
                for (let i = 0; i < st.length - 1; i++) {
                    if (value <= st[i + 1][0]) return mix(st[i][2], st[i + 1][2], (value - st[i][0]) / (st[i + 1][0] - st[i][0]));
                }
                return st[st.length - 1][2];
            }

            // The change's files by Structure-view id, built once per payload (every drawn node asks for it).
            let prByNodeFor = null, prByNodeMap = new Map();
            function prByNode() {
                const pr = ui.payload && ui.payload.pr;
                if (!pr) return new Map();
                if (pr !== prByNodeFor) {
                    prByNodeFor = pr;
                    prByNodeMap = new Map();
                    pr.files.forEach(function(f) { prByNodeMap.set('m:' + f.path, f); });
                }
                return prByNodeMap;
            }
            const verdictRank = { bug: 3, concern: 2, ok: 1 };

            // Absolute, explainable scales. A folder takes the colour of its worst file.
            const COMPLEXITY = { moderate: 11, complex: 21 };   // McCabe: 1–10 simple, 11–20 moderate, >20 complex
            const FIXES = { some: 2, many: 5 };                  // bug-fix commits touching a file

            // Contents and changes inside a file: parts of it, not nodes with facts of their own.
            const partKinds = ['collection', 'group', 'entity', 'change', 'changePart'];
            function isPart(node) { return partKinds.indexOf(node.kind) >= 0; }

            function snapshotMetrics() { return (ui.payload.snapshot && ui.payload.snapshot.metrics) || {}; }
            function metricsOf(ids) {
                const metrics = snapshotMetrics();
                return ids.map(function(id) { return metrics[id]; }).filter(Boolean);
            }
            function sumOf(items, field) { return items.reduce(function(a, item) { return a + item[field]; }, 0); }

            /** The file a part belongs to; the part itself when nothing above it is a file. */
            function owningFile(node, idx) {
                let file = node;
                while (file && file.kind !== 'file' && file.kind !== 'doc') file = file.parent != null ? idx.byId.get(file.parent) : null;
                return file || node;
            }

            /** The strongest rating found below a node (containers show their strongest part). */
            function inheritedRating(node, idx, filter) {
                let best = -1, label = null, provisional = false;
                (function walk(id) {
                    (idx.children.get(id) || []).forEach(function(k) {
                        const r = ratingOf(idx.byId.get(k));
                        if (r && levelRank(filter, r.level) > best) { best = levelRank(filter, r.level); label = r.level; provisional = !!r.provisional; }
                        walk(k);
                    });
                })(node.id);
                return { kind: 'ai', filter: filter, level: best, label: label, inherited: best >= 0, provisional: provisional };
            }

            function aiFacts(node, idx, filter) {
                const own = ratingOf(node);
                if (own) return { kind: 'ai', filter: filter, level: levelRank(filter, own.level), label: own.level, reason: own.reason, provisional: !!own.provisional };
                return inheritedRating(node, idx, filter);
            }

            /** The files a node stands for. Metrics are keyed by file path ("m:<path>"): code files, and in the Docs
             *  view documents (a section counts as its document). Complexity, tests and documentation coverage
             *  are about code, not notes. */
            function overlayFiles(node, idx) {
                const leaves = descendantsFiles(node.id, idx, []).map(function(id) { return idx.byId.get(id); })
                    .filter(function(n) { return n && (n.kind === 'file' || n.kind === 'doc' || n.kind === 'section'); });
                return {
                    all: Array.from(new Set(leaves.map(fileKey))),
                    code: Array.from(new Set(leaves.filter(function(n) { return n.kind === 'file' && n.language !== 'markdown'; }).map(fileKey))),
                };
            }

            function coverageFacts(files) {
                const cov = (ui.payload.snapshot && ui.payload.snapshot.coverage) || {};
                let fresh = 0, stale = 0, none = 0;
                files.code.forEach(function(id) {
                    const c = cov[id]; const s = c ? c.status : 'none';
                    if (s === 'fresh') fresh++; else if (s === 'stale') stale++; else none++;
                });
                const total = fresh + stale + none;
                return { kind: 'coverage', fresh: fresh, stale: stale, none: none, total: total,
                         ratio: total ? (fresh + stale) / total : 0 };
            }

            function changeOverlayFacts(files) {
                const pr = prByNode();
                let changed = 0, adds = 0, dels = 0, worst = 0, unreviewed = 0, findings = 0;
                files.all.forEach(function(id) {
                    const f = pr.get(id); if (!f) return;
                    changed++; adds += f.additions; dels += f.deletions;
                    findings += (f.findings || []).length;
                    if (f.verdict) worst = Math.max(worst, verdictRank[f.verdict] || 0); else unreviewed++;
                });
                return { kind: 'pr', changed: changed, adds: adds, dels: dels, worst: worst, unreviewed: unreviewed, findings: findings };
            }

            function testFacts(files) {
                const codeList = metricsOf(files.code);
                const sources = codeList.filter(function(m) { return !m.isTest; });
                const tested = sources.filter(function(m) { return m.tested; }).length;
                const withCoverage = sources.filter(function(m) { return m.lineCoverage != null; });
                const lines = sumOf(withCoverage, 'loc');
                const covered = withCoverage.reduce(function(a, m) { return a + m.loc * m.lineCoverage; }, 0);
                return { kind: 'tests', sources: sources.length, tested: tested,
                         tests: codeList.length - sources.length,
                         lineCoverage: lines ? covered / lines : null,
                         ratio: sources.length ? tested / sources.length : 0 };
            }

            function bugFacts(files) {
                const metrics = snapshotMetrics(), list = metricsOf(files.all);
                let worst = 0;
                /** @type {string | null} */
                let worstFile = null;
                files.all.forEach(function(id) { const m = metrics[id]; if (m && m.bugfixes > worst) { worst = m.bugfixes; worstFile = id; } });
                return { kind: 'bugs', fixes: sumOf(list, 'bugfixes'), commits: sumOf(list, 'commits'), files: list.length, worst: worst,
                         worstName: worstFile ? worstFile.split('/').pop() : null };
            }

            function freshnessFacts(files) {
                const ages = metricsOf(files.all).map(function(m) { return m.lastChanged; }).filter(function(t) { return t > 0; })
                    .sort(function(a, b) { return a - b; });
                if (!ages.length) return { kind: 'freshness', files: 0 };
                const now = Date.now() / 1000, halfYear = 182 * 86400;
                return { kind: 'freshness', files: ages.length,
                         newest: ages[ages.length - 1], median: ages[Math.floor(ages.length / 2)],
                         recentShare: ages.filter(function(t) { return now - t < halfYear; }).length / ages.length };
            }

            /** Facts of the complexity and size overlays: complexity looks at code only. */
            function measureFacts(files) {
                let worst = 0, worstName = null, complexFns = 0, fns = 0;
                const measured = metricsOf(ui.overlay === 'complexity' ? files.code : files.all);
                measured.forEach(function(m) {
                    fns += m.functions || 0;
                    complexFns += m.complexFunctions || 0;
                    if ((m.maxFunctionComplexity || 0) > worst) { worst = m.maxFunctionComplexity; worstName = m.maxFunctionName; }
                });
                return { kind: ui.overlay, worst: worst, worstName: worstName, complexFns: complexFns,
                         functions: fns, loc: sumOf(measured, 'loc'), files: measured.length };
            }

            /** @type {Map<string, (files: any) => any>} */
            const fileFacts = new Map(/** @type {any} */ ([
                ['coverage', coverageFacts], ['pr', changeOverlayFacts], ['tests', testFacts], ['bugs', bugFacts],
                ['freshness', freshnessFacts], ['complexity', measureFacts], ['size', measureFacts],
            ]));

            /** Overlay facts for a drawn node (aggregated over its files). */
            function overlayInfo(node, idx) {
                if (!overlayApplies()) return null;
                // Contents and changes inside a file show the file's colour.
                if (isPart(node)) node = owningFile(node, idx);
                const filter = currentFilter();
                if (filter) return aiFacts(node, idx, filter);
                const facts = fileFacts.get(ui.overlay);
                return facts ? facts(overlayFiles(node, idx)) : null;
            }

            /** The changed files inside a node, each once. */
            function changedFilesIn(node, idx) {
                const byPath = prByNode();
                const found = new Map();
                descendantsFiles(node.id, idx, []).forEach(function(id) {
                    const key = fileKey(idx.byId.get(id));
                    const f = key && !found.has(key) ? byPath.get(key) : null;
                    if (f) found.set(key, f);
                });
                return Array.from(found.values());
            }

            /** What the shown change did to a drawn node, whatever overlay colours it: how many changed files are in it
             *  (a container sums its files), their added and removed lines, and whether it is a file the change removes.
             *  Null when no change is shown or the node is not touched. */
            function changeFacts(node, idx) {
                const pr = ui.payload && ui.payload.pr;
                if (!pr || !changeShown() || isPart(node)) return null;
                const files = changedFilesIn(node, idx);
                if (!files.length) return null;
                const own = node.kind === 'file' ? prByNode().get(fileKey(node)) : null;
                return { changed: files.length, adds: sumOf(files, 'additions'), dels: sumOf(files, 'deletions'), removed: !!(own && own.deleted) };
            }

            function testValue(info) { return info.sources ? 100 * (info.lineCoverage != null ? info.lineCoverage : info.ratio) : null; }
            function worstValue(info) { return info.files ? info.worst : null; }
            function ageValue(info) { return info.files ? (Date.now() / 1000 - info.newest) / 86400 : null; }
            function documentedValue(info) { return info.total ? 100 * (info.fresh + 0.5 * info.stale) / info.total : null; }
            const numericValues = new Map([
                ['tests', testValue], ['bugs', worstValue], ['complexity', worstValue], ['freshness', ageValue], ['coverage', documentedValue],
            ]);

            /** The value a numeric overlay is coloured by, or null when it does not apply. */
            function overlayValue(info) {
                const value = info ? numericValues.get(info.kind) : null;
                return value ? value(info) : null;
            }

            /** "Only flagged": what deserves attention under the current overlay. */
            function overlayFlag(info) {
                if (!info) return false;
                if (info.kind === 'ai') return isSearch(info.filter) ? info.level === info.filter.levels.length - 1
                                                                     : info.level >= info.filter.levels.length - 2;
                if (info.kind === 'pr') return info.worst >= 2;
                const v = overlayValue(info);
                if (v == null) return false;
                if (info.kind === 'complexity') return v >= COMPLEXITY.moderate;
                if (info.kind === 'bugs') return v >= FIXES.some;
                if (info.kind === 'freshness') return v >= 183;
                return v < 70;   // tests, documentation
            }
            /** The colour of a changed node: its worst verdict, else "not reviewed". */
            function changeColor(info, c) {
                if (!info.changed) return null;
                if (info.worst === 3) return c.bad;
                if (info.worst === 2) return c.warn;
                if (info.worst === 1 && !info.unreviewed) return c.ok;
                return c.info;
            }

            function overlayColor(info, c) {
                if (!info) return null;
                if (info.kind === 'tests' && !info.sources) return info.tests ? c.info : null;
                if (info.kind === 'size') return null;
                if (info.kind === 'ai') return levelColor(info.filter, info.level, c);
                const scale = scales(c)[info.kind];
                if (scale) { const v = overlayValue(info); return v == null ? null : scaleColor(scale, v); }
                return info.kind === 'pr' ? changeColor(info, c) : null;
            }
        })(window['MVArchitecture']);
