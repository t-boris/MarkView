        // ============================================================================
        // Architecture tab — Cytoscape.js + ELK (vendor/js, loaded on first use).
        //
        // Swift pushes the whole state with showArchitecture(payload) (see
        // ArchitectureStore.payloadJSON). Views: modules | deployment | docs. Nodes nest
        // through `parent`; double-clicking a node expands it in place (drawn as a
        // container) and every file-level edge is lifted to the nearest node that is
        // currently drawn, so connections to the rest of the system stay visible.
        // Overlays colour the Modules view by documentation coverage or by a change
        // (branch, uncommitted work or GitHub PR) and its AI review.
        // ============================================================================

        // X-Ray tab, the first script: the tab's elements and state, library loading, the palette and the role colours.
        // The views, filters, texts, overlays and graph elements follow in markview-architecture-*.js.
        (function (A) {
            Object.assign(A, { loadELK, loadLibraries, palette, post });

            const container = document.getElementById('arch-container');
            A.container = container;
            if (!container) return;
            A.ready = true;

            const el = {
                graph: document.getElementById('arch-graph'),
                details: document.getElementById('arch-details'),
                crumbs: document.getElementById('arch-crumbs'),
                status: document.getElementById('arch-status'),
                legend: document.getElementById('arch-legend'),
                views: container.querySelectorAll('[data-arch-view]'),
                overlay: document.getElementById('arch-overlay'),
                flagged: document.getElementById('arch-flagged'),
                hide: document.getElementById('arch-hide'),
                prSource: document.getElementById('arch-pr-source'),
                prOpen: document.getElementById('arch-pr-open'),
                analyzePR: document.getElementById('arch-analyze-pr'),
                prNumber: document.getElementById('arch-pr-number'),
                prMap: document.getElementById('arch-pr-map'),
                prDate: document.getElementById('arch-pr-date'),
                history: document.getElementById('arch-history'),
                historyDay: document.getElementById('arch-history-day'),
                historyList: document.getElementById('arch-history-list'),
                review: document.getElementById('arch-review'),
                analyze: document.getElementById('arch-analyze'),
                codeTrace: document.getElementById('arch-code-trace'),
                rescan: document.getElementById('arch-rescan'),
                fit: document.getElementById('arch-fit'),
                progress: document.getElementById('arch-progress'),
                detailsResizer: document.getElementById('arch-details-resizer'),
                tempFilter: document.getElementById('arch-temp-filter'),
                detailsToggle: document.getElementById('arch-details-toggle'),
                stop: document.getElementById('arch-stop'),
                empty: document.getElementById('arch-empty'),
                deploy: document.getElementById('arch-deploy'),
                deployPicker: document.getElementById('arch-deploy-picker'),
            };
            A.el = el;

            const ui = {
                payload: null,
                view: 'logical',
                codeQuestions: {},
                scenarioFilter: '',
                scenarioOpen: {},
                scenarioAll: {},
                overlay: 'none',
                /** @type {{ kind: string, low: number, high: number } | null} */
                overlayRange: null,   // Size and Freshness: the smallest and the largest value among the boxes on screen
                onlyFlagged: false,
                hidden: new Set(),
                codeHidden: new Set(),
                codeFilterInitialized: false,
                ratingRequested: new Set(),   // parents whose children were sent for AI importance
                describeRequested: new Set(),
                expanded: { code: new Set(), logical: new Set(), modules: new Set(), deployment: new Set(), docs: new Set(), pr: new Set(),
                            'prfull:logical': new Set(), 'prfull:modules': new Set() },
                focus: { code: null, logical: null, modules: null, deployment: null, docs: null, pr: null, 'prfull:logical': null, 'prfull:modules': null },
                prView: null,       // the PR X-Ray's own view, built from the X-Ray and the change
                prTab: false,       // this page is the PR X-Ray tab (payload mode "pr")
                prMap: 'focused',   // PR X-Ray map: 'focused' (the parts the change touches) or 'full' (the whole X-Ray, changes marked)
                prFull: null,       // the full map's view: the X-Ray's own view plus the files the change removes or adds
                prExpandedFor: null, // change whose touched parts were opened on the full map
                historyOpen: false, // the date picker is shown (project X-Ray and PR X-Ray)
                flow: 'RIGHT',      // the direction the top level of the last connected graph was laid out in (BUG-111)
                selected: null,
                graphKey: null,     // view + snapshot version the canvas was built from
                drill: { code: null, logical: null },
                viewChosen: false,  // the user picked a view (no automatic fallback to Structure)
                root: null,         // root folder of the X-Ray shown (project or one of its folders)
                progress: null,     // live analysis progress (setArchitectureProgress)
                operations: null,   // project-root operations only; folder X-Rays receive none
            };
            A.ui = ui;
            A.cy = null;
            A.flowToken = 0; // a layout that starts while a direction is still being chosen replaces it
            let libs = null;

            function post(action, fields) {
                // A file opened while a change is shown opens on that change (viewer's "Pull request" lens).
                if (action === 'openFile' && ui.payload && ui.payload.pr && (ui.view === 'pr' || ui.prTab || ui.overlay === 'pr')) {
                    fields = Object.assign({ fromPR: true }, fields || {});
                }
                sendToSwift('arch', Object.assign({ action: action }, fields || {}));
            }

            function loadScript(src) {
                return new Promise(function(resolve, reject) {
                    const s = document.createElement('script');
                    s.src = src;
                    s.onload = resolve;
                    s.onerror = function() { reject(new Error(src + ' failed to load')); };
                    document.head.appendChild(s);
                });
            }

            let elkLibrary;
            function loadELK() {
                if (!elkLibrary) elkLibrary = loadScript('vendor/js/elk.bundled.js').catch(function(error) { elkLibrary = null; throw error; });
                return elkLibrary;
            }

            function loadLibraries() {
                if (libs) return libs;
                libs = Promise.all([loadScript('vendor/js/cytoscape.min.js'), loadELK()])
                    .then(function() { return loadScript('vendor/js/cytoscape-elk.js'); })
                    .then(function() { cytoscape.use(cytoscapeElk); })
                    .catch(function(error) { libs = null; throw error; });
                return libs;
            }

            const isDark = function() { return document.documentElement.getAttribute('data-theme') === 'dark'; };
            function palette() {
                const t = MarkViewThemes.token, dark = isDark();
                return { bg: t('--arch-bg'), node: t('--arch-node'), box: t('--arch-box'), boxAlpha: dark ? 0.07 : 0.045, boxLine: t('--arch-box-line'),
                         line: t('--arch-line'), text: t('--arch-text'), mute: t('--arch-mute'), accent: t('--arch-accent'), ok: t('--arch-ok'),
                         warn: t('--arch-warn'), bad: t('--arch-bad'), info: t('--arch-info'), dim: dark ? 0.28 : 0.3 };
            }
            // With no overlay, boxes are coloured by the role the AI gave them (legend below).
            const roleNames = { presentation: 'Presentation', application: 'Application', infrastructure: 'Infrastructure', platform: 'Shared platform', other: 'Layer not determined', ui: 'UI', api: 'API', domain: 'Domain logic', data: 'Data', infra: 'Infrastructure',
                integration: 'Integration', tooling: 'Tooling', tests: 'Tests', docs: 'Docs', config: 'Config',
                shared: 'Shared', app: 'App' };
                A.roleNames = roleNames;
            const roleColor = { presentation: '#6c8cff', application: '#b07cff', infrastructure: '#8a94a6', platform: '#5bb3a8', other: '#9aa3b2', ui: '#6c8cff', api: '#b07cff', domain: '#2fa37a', data: '#d9822b', infra: '#8a94a6',
                integration: '#b98ad6', tooling: '#8a94a6', tests: '#a0a7b1', docs: '#4aa3c4', config: '#a0a7b1',
                shared: '#5bb3a8', app: '#6c8cff' };
                A.roleColor = roleColor;

        })(window.MVArchitecture = {});
