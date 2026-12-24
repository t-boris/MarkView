        // X-Ray tab: what the scan knows about a box of a code view: health, documentation and changes.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                addRow, ago, appendText, changeRow, codeViews, descendantsFiles, fileKey, linkButton, overlayInfo, post,
                prByNode, ui
            } = A;
            Object.assign(A, { renderCodeFacts });

            function renderCodeFacts(d, node, idx, snap) {
                if (!codeViews[ui.view]) return;
                renderHealth(d, node, idx, snap.metrics || {});
                renderDocumentation(d, node, idx, snap.coverage || {});
                if (ui.payload.pr) renderNodeChanges(d, node, idx);
            }

            /** Complexity, history and tests of the files in the box. */
            function renderHealth(d, node, idx, metrics) {
                const files = descendantsFiles(node.id, idx, []).map(function(id) { return idx.byId.get(id); })
                    .filter(function(n) { return n && n.kind === 'file'; })
                    .map(function(n) { return metrics[fileKey(n)]; }).filter(Boolean);
                if (!files.length) return;
                appendText(d, 'h5', '', 'Health');
                renderComplexity(d, files);
                renderHistory(d, files);
                renderTestFacts(d, files, node.kind === 'file' ? metrics[fileKey(node)] : null);
            }

            function sumOf(files, key) {
                return files.reduce(function(a, m) { return a + (m[key] || 0); }, 0);
            }

            function renderComplexity(d, files) {
                const worstFn = files.reduce(function(a, m) { return (m.maxFunctionComplexity || 0) > (a ? a.maxFunctionComplexity : 0) ? m : a; }, null);
                addRow(d, 'Functions', String(sumOf(files, 'functions')));
                if (worstFn) addRow(d, 'Most complex', worstFn.maxFunctionComplexity + (worstFn.maxFunctionName ? ' — ' + worstFn.maxFunctionName : ''));
                addRow(d, 'Functions > 10', String(sumOf(files, 'complexFunctions')));
            }

            function renderHistory(d, files) {
                const commits = sumOf(files, 'commits'), bugfixes = sumOf(files, 'bugfixes');
                addRow(d, 'Commits', commits ? String(commits) : '');
                addRow(d, 'Bug-fix commits', bugfixes ? String(bugfixes) : '0');
                const newest = files.reduce(function(a, m) { return Math.max(a, m.lastChanged || 0); }, 0);
                if (newest) addRow(d, 'Last changed', ago(newest));
                if (files.length > 1) {
                    const recent = files.filter(function(m) { return m.lastChanged && Date.now() / 1000 - m.lastChanged < 182 * 86400; }).length;
                    addRow(d, 'Changed in 6 months', recent + ' of ' + files.length + ' files');
                }
            }

            /** `own` is the metrics of the selected file itself; null for a folder or a component. */
            function renderTestFacts(d, files, own) {
                if (own) { renderFileTests(d, own); return; }
                const sources = files.filter(function(m) { return !m.isTest; });
                const tested = sources.filter(function(m) { return m.tested; }).length;
                if (sources.length) addRow(d, 'Tested files', tested + ' of ' + sources.length);
            }

            function renderFileTests(d, m) {
                let tests = m.tested ? 'tested' : 'none found';
                if (m.isTest) tests = 'this is a test file';
                addRow(d, 'Tests', tests);
                if (m.lineCoverage != null) addRow(d, 'Line coverage', Math.round(m.lineCoverage * 100) + '%');
                (m.testFiles || []).forEach(function(t) { d.appendChild(linkButton(t, function() { post('openFile', { path: t }); }, 'arch-path')); });
            }

            function renderDocumentation(d, node, idx, coverage) {
                if (node.kind === 'file') renderFileDocumentation(d, node, coverage[fileKey(node)]);
                else if (ui.overlay === 'coverage') renderFolderDocumentation(d, overlayInfo(node, idx));
            }

            function renderFileDocumentation(d, node, c) {
                appendText(d, 'h5', '', 'Documentation');
                appendText(d, 'p', '', documentationStatus(c ? c.status : 'none'));
                (c ? c.docs : []).forEach(function(doc) {
                    d.appendChild(linkButton(doc, function() { post('openFile', { path: doc, find: node.name }); }, 'arch-path'));
                });
            }

            function documentationStatus(status) {
                if (status === 'fresh') return 'Documented.';
                return status === 'stale' ? 'Documented, but the code changed after the documents.' : 'No document mentions this file or its folders.';
            }

            function renderFolderDocumentation(d, info) {
                if (!info || !info.total) return;
                appendText(d, 'h5', '', 'Documentation');
                addRow(d, 'Documented', info.fresh + ' of ' + info.total);
                addRow(d, 'Outdated docs', info.stale ? String(info.stale) : '');
                addRow(d, 'Undocumented', info.none ? String(info.none) : '');
            }

            function renderNodeChanges(d, node, idx) {
                const pr = prByNode();
                const changes = descendantsFiles(node.id, idx, []).map(function(id) { return pr.get(fileKey(idx.byId.get(id))); }).filter(Boolean);
                if (!changes.length) return;
                appendText(d, 'h5', '', 'Changes in ' + ui.payload.pr.source.title);
                changes.forEach(function(f) { d.appendChild(changeRow(f)); });
            }
        })(/** @type {any} */ (window).MVArchitecture);
