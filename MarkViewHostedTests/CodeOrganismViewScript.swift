/// Drives the Organism view the way a person would and reports what it showed.
let organismViewScript = """
    const rootPath = root;
    const orgState = JSON.parse(stateJSON);
    const snapPayload = {
        root: rootPath,
        snapshot: {
            views: [{ id: 'modules', nodes: [{ id: 'm:', kind: 'root', name: 'Repo' }], edges: [] }],
            coverage: {},
            metrics: {},
            deploymentHints: [],
            scannedAt: new Date().toISOString()
        }
    };
    window.showArchitecture(snapPayload);
    const orgBtn = document.querySelector('[data-arch-view="organism"]');
    if (!orgBtn) return JSON.stringify({ error: 'missing organism button' });
    orgBtn.click();
    window.setOrganismState(rootPath, orgState);

    // Wait up to 4s for lazy vendor/js/three.bundle.js to load into window.MVThree
    const start = Date.now();
    while (!window.MVThree && Date.now() - start < 4000) {
        await new Promise(r => setTimeout(r, 40));
    }

    const section = document.getElementById('arch-organism');
    const labelsBtn = section && section.querySelector('button[data-organism-control="labels"]');
    if (labelsBtn) {
        labelsBtn.click();
    }
    const labelsAfterToggle = labelsBtn ? labelsBtn.getAttribute('aria-pressed') : null;

    // Open source through mvBridge contract validation from the Organism view
    const firstFile = orgState.model.files[0];
    const sentOpen = window.mvBridge.send('arch', {
        action: 'organismOpenSource',
        snapshotId: orgState.currentSnapshotId,
        path: firstFile.filePath,
        line: 1
    }, 'bridge');

    const langPills = section ? section.querySelectorAll('.organism-precision-badge').length : 0;
    const atlasBtns = section ? Array.from(section.querySelectorAll('.organism-atlas-strip button')) : [];
    const atlasLayers = atlasBtns.length;
    const atlasLabels = atlasBtns.map(b => (b.textContent || '').trim());
    const atlasAllPressedInitially = atlasBtns.every(b => b.getAttribute('aria-pressed') === 'true');
    const atlasDistinctColors = new Set(atlasBtns.map(b => (b.style.getPropertyValue('--layer-color') || '').trim().toLowerCase()).filter(Boolean)).size;
    // Verify multi-select toggle: clicking one layer turns ONLY it off (plus All off), DEC-022
    const foundLayerBtn = atlasBtns.find(b => (b.textContent || '').trim() === 'Foundation');
    const allLayerBtn = atlasBtns.find(b => (b.textContent || '').trim() === 'All');
    let foundationAfterToggleOff = null;
    let allAfterFoundationOff = null;
    if (foundLayerBtn && allLayerBtn) {
        foundLayerBtn.click();
        foundationAfterToggleOff = foundLayerBtn.getAttribute('aria-pressed');
        allAfterFoundationOff = allLayerBtn.getAttribute('aria-pressed');
        allLayerBtn.click();
    }
    // Verify Security layer solo (via dblclick) renders Security & Trust Boundaries inspector view (DEC-019, DEC-022)
    const secLayerBtn = atlasBtns.find(b => (b.textContent || '').trim() === 'Security');
    let securityHeading = '';
    let transportWhileSecuritySolo = null;
    if (secLayerBtn) {
        secLayerBtn.dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true }));
        securityHeading = ((section && section.querySelector('.organism-hero-card h4')) || {}).textContent || '';
        const trBtn = atlasBtns.find(b => (b.textContent || '').trim() === 'Transport');
        transportWhileSecuritySolo = trBtn ? trBtn.getAttribute('aria-pressed') : null;
        if (allLayerBtn) allLayerBtn.click();
    }
    const panBtn = section && section.querySelector('button[data-organism-control="pan-mode"]');
    if (panBtn) panBtn.click();
    const panAfterToggle = panBtn ? panBtn.getAttribute('aria-pressed') : null;
    // Verify Shell / Peel / Inside Only mode switching, recursive Module -> File -> Function drill-down & Breadcrumbs (DEC-017, DEC-021, DEC-022)
    const peelBtn = section && section.querySelector('button[data-organism-control="peel-mode"]');
    if (peelBtn) peelBtn.click();
    const peelAfterToggle = peelBtn ? peelBtn.getAttribute('aria-pressed') : null;
    const insideBtn = section && section.querySelector('button[data-organism-control="inside-mode"]');
    if (insideBtn) insideBtn.click();
    const insideAfterToggle = insideBtn ? insideBtn.getAttribute('aria-pressed') : null;
    const insideBanner = section && section.querySelector('.organism-inside-banner');
    const insideBannerVisible = !!(insideBanner && !insideBanner.hidden);
    const insideBannerTitle = (insideBanner && insideBanner.querySelector('.organism-inside-title') || {}).textContent || '';
    const breadcrumbCount = insideBanner ? insideBanner.querySelectorAll('.organism-breadcrumbs .organism-crumb-btn').length : 0;
    const soloShellBtn = section && section.querySelector('button[data-organism-control="solo-shell-toggle"]');
    const soloShellInitial = soloShellBtn ? soloShellBtn.getAttribute('aria-pressed') : null;
    if (soloShellBtn) soloShellBtn.click();
    const soloShellAfterToggle = soloShellBtn ? soloShellBtn.getAttribute('aria-pressed') : null;
    // Drill deeper from Module -> File -> Function via Inspector buttons and verify breadcrumbs grow 2 -> 3 -> 4!
    let fileBreadcrumbCount = 0;
    let fnBreadcrumbCount = 0;
    const fileDiveBtn = section && Array.from(section.querySelectorAll('.organism-file-card button')).find(b => (b.textContent || '').includes('Inside'));
    if (fileDiveBtn) {
        fileDiveBtn.click();
        fileBreadcrumbCount = insideBanner ? insideBanner.querySelectorAll('.organism-breadcrumbs .organism-crumb-btn').length : 0;
        const fnDiveBtn = section && Array.from(section.querySelectorAll('.organism-item-row button')).find(b => (b.textContent || '').includes('Focus'));
        if (fnDiveBtn) {
            fnDiveBtn.click();
            fnBreadcrumbCount = insideBanner ? insideBanner.querySelectorAll('.organism-breadcrumbs .organism-crumb-btn').length : 0;
        }
    }
    const exitInsideBtn = section && section.querySelector('button[data-organism-control="exit-inside"]');
    if (exitInsideBtn) exitInsideBtn.click();
    const insideBannerHiddenAfterExit = !!(insideBanner && insideBanner.hidden);
    const shellBtn = section && section.querySelector('button[data-organism-control="shell-mode"]');
    const shellAfterExit = shellBtn ? shellBtn.getAttribute('aria-pressed') : null;
    // Return inspector to System Overview before asserting the 4 overview KPI tiles
    const overviewBackBtn = section && Array.from(section.querySelectorAll('.organism-inspector-head-actions button')).find(b => (b.textContent || '').includes('Overview'));
    if (overviewBackBtn && !overviewBackBtn.hidden) overviewBackBtn.click();
    // Verify Static Imports & Backbone toggles (DEC-018)
    const importsBtn = section && section.querySelector('button[data-organism-control="static-imports"]');
    if (importsBtn) importsBtn.click();
    const importsAfterToggle = importsBtn ? importsBtn.getAttribute('aria-pressed') : null;
    const backboneBtn = section && section.querySelector('button[data-organism-control="backbone-toggle"]');
    if (backboneBtn) backboneBtn.click();
    const backboneAfterToggle = backboneBtn ? backboneBtn.getAttribute('aria-pressed') : null;
    const hasNavHud = !!(section && section.querySelector('.organism-nav-hud'));
    const hasRevisionSelect = !!(section && section.querySelector('select[data-organism-control="revision-select"]'));
    const hasCompareSelect = !!(section && section.querySelector('select[data-organism-control="compare-revision-select"]'));
    const hasSearchInput = !!(section && section.querySelector('.organism-search-input'));
    const inspectorHeading = (section && section.querySelector('.organism-inspector-head h4') || {}).textContent || '';
    const kpiTiles = section ? section.querySelectorAll('.organism-kpi-tile').length : 0;
    // Verify collapsible sections never flex-shrink/clip and the inspector body scrolls when overflowing.
    const inspBody = section && section.querySelector('.organism-inspector-body');
    const openSections = section ? Array.from(section.querySelectorAll('details.organism-section[open]')) : [];
    const clippedSections = openSections.filter(d => d.scrollHeight > d.clientHeight + 2).length;
    let inspectorScrollable = false;
    if (inspBody) {
        const origMaxH = inspBody.style.maxHeight;
        inspBody.style.maxHeight = '220px';
        inspBody.scrollTop = 120;
        inspectorScrollable = inspBody.scrollHeight > inspBody.clientHeight && inspBody.scrollTop > 0;
        inspBody.style.maxHeight = origMaxH;
        inspBody.scrollTop = 0;
    }
    const archLegend = document.getElementById('arch-legend');
    const archLegendHidden = !archLegend || getComputedStyle(archLegend).display === 'none';
    const identityCard = section && section.querySelector('.organism-identity-card');
    const identityVisible = !!(identityCard && !identityCard.hidden);
    const hasCanvas = !!(section && section.querySelector('canvas'));
    const hasThree = !!(window.MVThree && window.MVThree.Scene && window.MVThree.OrbitControls);
    const visible = !!(section && !section.hidden);

    // Focus bar: search isolates its results, Active only, a signal stepped from the selection, and arrangements.
    const control = name => section && section.querySelector('[data-organism-control="' + name + '"]');
    const shown = () => { const stats = window.MVArchitecture.organism.getStats(); return stats ? stats.visibleModules : -1; };
    const pause = ms => new Promise(r => setTimeout(r, ms));
    const banner = section && section.querySelector('.organism-focus-banner');
    const bannerText = () => (banner && !banner.hidden) ? (banner.querySelector('.organism-focus-banner-text') || {}).textContent || '' : '';
    const focus = { errors: [], totalModules: orgState.model.modules.length };
    const onPageError = e => focus.errors.push(String(e && e.message || e));
    window.addEventListener('error', onPageError);
    try {
        focus.shownAtStart = shown();
        focus.bannerHiddenAtStart = !!(banner && banner.hidden);
        const searchInput = section.querySelector('.organism-search-input');
        searchInput.value = 'Charge';
        searchInput.dispatchEvent(new Event('input', { bubbles: true }));
        await pause(450);
        focus.searchBanner = bannerText();
        focus.shownWhileSearching = shown();
        focus.searchHits = section.querySelectorAll('.organism-search-hit').length;
        const handlerFile = orgState.model.files.find(f => f.filePath === 'internal/adapter/gateway.go');
        window.setOrganismContentSearch(rootPath, {
            snapshotId: orgState.currentSnapshotId, query: 'Charge', truncated: false, error: null,
            hits: [{ filePath: handlerFile.filePath, line: 6, count: 1, snippet: 'return payment.Handler{}.Charge()' }]
        });
        focus.contentHits = section.querySelectorAll('.organism-content-hit').length;
        focus.contentBanner = bannerText();
        focus.shownWithContentHit = shown();
        const firstHit = section.querySelector('.organism-search-hit');
        if (firstHit) firstHit.click();
        focus.bannerAfterOpeningHit = bannerText();
        focus.backToResults = !!Array.from(section.querySelectorAll('button')).find(b => (b.textContent || '').includes('Search results'));
        control('active-mark').click();
        control('focus-clear').click();
        focus.searchValueAfterClear = searchInput.value;
        focus.shownAfterClear = shown();
        control('active-only').click();
        focus.activeOnlyPressed = control('active-only').getAttribute('aria-pressed');
        focus.activeBanner = bannerText();
        focus.shownActiveOnly = shown();
        control('active-add-linked').click();
        focus.shownActiveWithLinked = shown();
        control('active-only').click();
        focus.shownAfterActiveOff = shown();
        control('signal-start').click();
        focus.signalBanner = bannerText();
        focus.shownSignalStart = shown();
        control('signal-next').click();
        focus.signalBannerNext = bannerText();
        control('focus-clear').click();
        focus.bannerHiddenAfterSignal = !!(banner && banner.hidden);
        const arrange = control('arrange-mode');
        focus.arrangeModes = Array.from(arrange.options).map(o => o.value);
        for (const mode of focus.arrangeModes) {
            arrange.value = mode;
            arrange.dispatchEvent(new Event('change', { bubbles: true }));
            await pause(60);
            focus['shownArranged_' + mode] = shown();
        }
        arrange.value = 'organs';
        arrange.dispatchEvent(new Event('change', { bubbles: true }));
        control('active-clear').click();
        focus.activeOnlyLabelAfterClear = (control('active-only').textContent || '').trim();
    } catch (e) {
        focus.errors.push('threw: ' + String(e && e.stack || e));
    }
    // Aim the saved camera through an actual member. The shell must win the same ray.
    const atlasChecks = [];
    const requireAtlas = (ok, message) => {
        if (!ok) throw new Error(message);
        atlasChecks.push(message);
    };
    const card = () => section.querySelector('.organism-hero-card[data-organ-id]');
    const groups = orgState.model.anatomy.organGroups;
    const single = groups.find(g => g.moduleIds.length === 1 && g.moduleIds.includes('mod:cmd/server'));
    const multi = groups.find(g => g.moduleIds.includes('mod:internal/payment'));
    const overview = () => { if (!overviewBackBtn.hidden) overviewBackBtn.click(); };
    const byId = (selector, id) => Array.from(section.querySelectorAll(selector)).find(el => !el.hidden && el.dataset.organId === id);
    const canvas = section.querySelector('canvas');
    const reachable = el => {
        const box = el.getBoundingClientRect();
        const top = document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2);
        return !!top && el.contains(top);
    };
    // Synthetic pointer IDs have no OS capture. Leave raycasting and the selection handlers intact.
    canvas.setPointerCapture = () => {};
    canvas.releasePointerCapture = () => {};
    labelsBtn.click();
    try {
        for (const theme of ['light', 'dark']) {
            document.documentElement.dataset.theme = theme;
            window.MVArchitecture.organism.setTheme();
            for (const group of [single, multi]) {
                overview();
                const label = theme + ' ' + group.name;
                const target = orgState.layout.modulePositions[group.moduleIds[0]].position;
                orgState.layout.camera = { target, position: { x: target.x, y: target.y || 0.001, z: target.z + group.radius * 5 + 12 }, fov: 50 };
                orgState.model.snapshotId = label;
                window.setOrganismState(rootPath, orgState);
                const row = byId('.organism-search-hit[data-organ-id]', group.id);
                row.click();
                const summary = card().textContent;
                requireAtlas(card().dataset.organId === group.id, label + ' outline');
                const sections = Array.from(inspBody.querySelectorAll('.organism-section-title'), el => el.textContent);
                requireAtlas(['Modules', 'Cells', 'Inputs and entry points', 'Outputs', 'State', 'Neighbors'].every(t => sections.includes(t))
                    && summary.includes('Inferred') && summary.includes(group.paths[0]), label + ' inspector');
                const members = () => inspBody.querySelectorAll('.organism-section .organism-search-hit');
                const count = members().length;
                for (let i = 0; i < count; i++) {
                    members()[i].click();
                    inspBody.querySelector('.organism-organ-back').click();
                    if (card()?.dataset.organId !== group.id) throw new Error(label + ' return from row ' + i);
                }
                requireAtlas(count >= group.moduleIds.length + 1, label + ' inspect members and return');
                overview();
                const rect = canvas.getBoundingClientRect();
                const point = { clientX: rect.left + rect.width / 2, clientY: rect.top + rect.height / 2, bubbles: true, pointerId: 1, pointerType: 'mouse' };
                canvas.dispatchEvent(new PointerEvent('pointerdown', point));
                canvas.dispatchEvent(new PointerEvent('pointerup', point));
                requireAtlas(card()?.dataset.organId === group.id && card().textContent === summary, label + ' surface');
                const chip = byId('.organism-label[data-organ-id]', group.id);
                requireAtlas(chip && reachable(chip), label + ' label hit area');
                overview();
                chip.click();
                requireAtlas(card()?.dataset.organId === group.id && card().textContent === summary, label + ' label');
                control('open-cutaway').click();
                const plane = section.querySelector('.organism-cutaway');
                const cell = plane.querySelector('.organism-cut-cell');
                requireAtlas(reachable(cell), label + ' cell hit area');
                cell.click();
                requireAtlas(!plane.hidden && cell.getAttribute('aria-pressed') === 'true' &&
                    inspBody.querySelector('.organism-hero-card h4')?.textContent === cell.textContent, label + ' cell');
                const sourceButton = Array.from(inspBody.querySelectorAll('button')).find(b => b.textContent.includes('Open Source'));
                sourceButton.click();
                window.leaveArchitectureView();
                window.showArchitecture(snapPayload);
                requireAtlas(!plane.hidden && inspBody.querySelector('.organism-hero-card h4')?.textContent === cell.textContent,
                    label + ' return from source');
                inspBody.querySelector('.organism-organ-back').click();
                requireAtlas(card()?.dataset.organId === group.id && !plane.hidden, label + ' source and cell breadcrumb');
                if (group === multi) {
                    const connection = plane.querySelector('[data-pick-kind="fileDependency"]');
                    requireAtlas(reachable(connection), label + ' connection hit area');
                    connection.click();
                    requireAtlas(inspBody.querySelectorAll('.organism-endpoint-btn').length === 2 &&
                        connection.getAttribute('aria-pressed') === 'true', label + ' internal connection');
                } else {
                    const port = plane.querySelector('.organism-rim-port');
                    requireAtlas(reachable(port), label + ' port hit area');
                    port.click();
                    requireAtlas(inspBody.querySelector('[data-port-id]')?.dataset.portId === port.dataset.pickId, label + ' port');
                }
                plane.querySelector('[data-organism-control="close-cutaway"]').click();
                requireAtlas(plane.hidden && card()?.dataset.organId === group.id && card().textContent === summary, label + ' restore');
                overview();
                requireAtlas(!!byId('.organism-search-hit[data-organ-id]', group.id), label + ' back to overview');
            }
        }
    } catch (e) {
        focus.errors.push('Atlas after ' + atlasChecks.at(-1) + ': ' + String(e) + ' ' + e.stack);
    }
    window.removeEventListener('error', onPageError);

    return JSON.stringify({
        atlasChecks,
        focus,
        visible,
        hasCanvas,
        hasThree,
        langPills,
        atlasLayers,
        atlasLabels,
        atlasAllPressedInitially,
        atlasDistinctColors,
        foundationAfterToggleOff,
        allAfterFoundationOff,
        securityHeading,
        transportWhileSecuritySolo,
        hasNavHud,
        hasRevisionSelect,
        hasCompareSelect,
        panAfterToggle,
        peelAfterToggle,
        insideAfterToggle,
        insideBannerVisible,
        insideBannerTitle,
        breadcrumbCount,
        fileBreadcrumbCount,
        fnBreadcrumbCount,
        soloShellInitial,
        soloShellAfterToggle,
        insideBannerHiddenAfterExit,
        shellAfterExit,
        importsAfterToggle,
        backboneAfterToggle,
        hasSearchInput,
        inspectorHeading,
        kpiTiles,
        clippedSections,
        inspectorScrollable,
        archLegendHidden,
        identityVisible,
        labelsAfterToggle,
        sentOpen
    });
    """
