// Code Organism view: one focus at a time, the focus bar and the message bus inspectors.
(function (V, M, A) {
    'use strict';

    if (!V) return;

    V.currentFocusLayer = currentFocusLayer;
    V.applyFocus = applyFocus;
    V.clearCurrentFocusLayer = clearCurrentFocusLayer;
    V.refreshFocusForModel = refreshFocusForModel;
    V.countLabel = countLabel;
    V.syncFocusBar = syncFocusBar;
    V.hitRow = hitRow;
    V.organOfModule = organOfModule;
    V.pinOrgan = pinOrgan;
    V.focusActionRow = focusActionRow;
    V.signalStepsSection = signalStepsSection;
    V.renderMessageBusInspector = renderMessageBusInspector;
    V.renderMessageSubjectInspector = renderMessageSubjectInspector;

    // ---- One focus at a time

    /** What limits the view now: a signal, then a search, then a pinned group, then Active only. */
    function currentFocusLayer() {
        if (V.signal && V.signal.propagation) return 'signal';
        if (V.searchState && V.searchQuery.trim().length >= 2) return 'search';
        if (V.pinnedFocus) return 'pinned';
        if (V.activeOnly && V.activeEntries.size) return 'active';
        return null;
    }

    /** @param {{ autoZoom?: boolean }=} opts */
    /** @type {any} */ V.atlasFocus = null;

    function applyFocus(opts) {
        const layer = currentFocusLayer();
        /** @type {any} */ let focus = null;
        /** @type {any} */ let lit = null;
        V.signalFrameCache = null;
        if (layer === 'signal' && V.signal) {
            const frame = M.signalFrame(V.signal.propagation, V.signal.step, V.visibleIdx);
            V.signalFrameCache = frame;
            focus = frame.focus;
            lit = {
                moduleIds: frame.litModuleIds, fileIds: frame.litFileIds, functionIds: frame.litFunctionIds,
                vesselIds: frame.litVesselIds, busSpokes: frame.litBusSpokes
            };
        } else if (layer === 'search') {
            // A search with no result hides nothing: an empty organism would say nothing about why.
            focus = V.searchState.total ? V.searchState.focus : null;
        } else if (layer === 'pinned' && V.pinnedFocus) {
            focus = V.pinnedFocus.focus;
        } else if (layer === 'active') {
            focus = M.focusFromEntries(V.visibleModel, V.visibleIdx, Array.from(V.activeEntries.values()).filter(V.entryItem));
            if (M.focusIsEmpty(focus)) focus = null;
        }
        V.atlasFocus = focus;
        if (layer === 'search' || layer === 'active') V.enterFocus();
        if (V.sceneApi) {
            V.sceneApi.setLit(lit);
            V.sceneApi.setFocus(focus, { autoZoom: Boolean(opts && opts.autoZoom) });
        }
        if (V.focusReturn && !V.searchQuery.trim() && !V.activeOnly) {
            const saved = V.focusReturn;
            V.focusReturn = null;
            V.navigation.length = 0;
            V.restoreView(saved, true);
        }
        syncFocusBanner();
    }

    function clearCurrentFocusLayer() {
        const layer = currentFocusLayer();
        if (layer === 'signal') V.stopSignal();
        else if (layer === 'search') V.clearSearch();
        else if (layer === 'pinned') V.clearPinnedFocus();
        else if (layer === 'active') V.setActiveOnly(false);
    }

    /** After the scene got a new model: what was marked, traced or searched is applied to it again. */
    function refreshFocusForModel() {
        if (!V.sceneApi) return;
        V.sceneApi.setRegionsVisible(V.regionsVisible);
        V.sceneApi.setActiveMarks(new Set(V.activeEntries.keys()));
        if (V.signal) {
            if (V.entryItem(V.signal.origin)) {
                V.signal.propagation = M.propagateSignal(V.signalGraph(), V.visibleIdx, V.signal.origin, {
                    kinds: V.signalKinds, direction: V.signalDirection, maxSteps: 24
                });
                V.signal.step = Math.max(0, Math.min(V.signal.step, V.signal.propagation.steps.length - 1));
            } else {
                V.stopSignalTimer();
                V.signal = null;
            }
        }
        if (V.pinnedFocus && V.pinnedFocus.focus && V.pinnedFocus.focus.moduleIds) {
            const alive = Array.from(V.pinnedFocus.focus.moduleIds).some(function (id) { return V.visibleIdx && V.visibleIdx.modulesById.has(id); });
            if (!alive) V.pinnedFocus = null;
        }
        if (V.searchQuery.trim() && V.visibleModel) {
            const q = V.searchQuery.trim();
            const hits = V.contentSearch && V.contentSearch.query.toLowerCase() === q.toLowerCase() ? V.contentSearch.hits : [];
            V.searchState = M.searchFocus(V.visibleModel, V.visibleIdx, q, hits);
        } else {
            V.searchState = null;
        }
        applyFocus({ autoZoom: false });
        syncFocusBar();
    }

    /** @param {number} n @param {string} one @param {string} many */
    function countLabel(n, one, many) {
        return n + ' ' + (n === 1 ? one : many);
    }

    function syncFocusBanner() {
        const layer = currentFocusLayer();
        V.focusBanner.hidden = !layer;
        V.focusBanner.dataset.layer = layer || '';
        if (!layer) return;
        let text = '';
        if (layer === 'signal' && V.signal && V.signalFrameCache) {
            const frame = V.signalFrameCache;
            const name = V.entryName(V.signal.origin);
            const lead = V.signalDirection === 'upstream' ? '⚡ What reaches ' : '⚡ Signal from ';
            if (frame.stepCount <= 1) {
                text = lead + name + ': nothing over the chosen kinds of links';
            } else if (frame.stepIndex === 0) {
                text = lead + name + ' · start';
            } else {
                const parts = [];
                if (frame.litModuleIds.size) parts.push(countLabel(frame.litModuleIds.size, 'module', 'modules'));
                if (frame.litFileIds.size) parts.push(countLabel(frame.litFileIds.size, 'file', 'files'));
                if (frame.litFunctionIds.size) parts.push(countLabel(frame.litFunctionIds.size, 'function', 'functions'));
                text = lead + name + ' · step ' + frame.stepIndex + ' of ' + (frame.stepCount - 1) + ' · lit: ' + (parts.join(', ') || 'nothing new');
            }
        } else if (layer === 'search' && V.searchState) {
            const c = V.searchState.counts;
            const parts = [];
            if (c.modules) parts.push(countLabel(c.modules, 'module', 'modules'));
            if (c.files) parts.push(countLabel(c.files, 'file name', 'file names'));
            if (c.functions) parts.push(countLabel(c.functions, 'function', 'functions'));
            if (c.subjects) parts.push(countLabel(c.subjects, 'subject', 'subjects'));
            if (c.peers) parts.push(countLabel(c.peers, 'outside peer', 'outside peers'));
            if (c.contentFiles) parts.push(countLabel(c.contentFiles, 'file by its text', 'files by their text'));
            text = 'Search "' + V.searchQuery.trim() + '": ' + (parts.length ? parts.join(' · ') : 'no matches, nothing is hidden');
            if (V.contentSearchPending) text += ' · searching inside files…';
        } else if (layer === 'pinned' && V.pinnedFocus) {
            text = V.pinnedFocus.label;
        } else if (layer === 'active') {
            const missing = Array.from(V.activeEntries.values()).filter(entry => !V.entryItem(entry)).length;
            text = 'Active only: ' + countLabel(V.activeEntries.size, 'element', 'elements') +
                (missing ? ' · ' + missing + ' unavailable in this scope' : '') +
                (missing === V.activeEntries.size ? ' · showing full anatomy' : '');
        }
        V.focusBannerText.textContent = text;
    }

    function syncFocusBar() {
        V.arrangeSelect.value = V.arrangeMode;
        V.regionsBtn.classList.toggle('on', V.regionsVisible);
        V.regionsBtn.setAttribute('aria-pressed', String(V.regionsVisible));

        const entry = V.selectionEntry();
        const marked = V.isEntryActive(entry);
        V.markActiveBtn.disabled = !entry;
        V.markActiveBtn.textContent = marked ? '★ Active' : '☆ Mark';
        V.markActiveBtn.classList.toggle('on', marked);
        V.markActiveBtn.setAttribute('aria-pressed', String(marked));
        V.addLinkedBtn.disabled = !entry;
        V.activeOnlyBtn.disabled = !V.activeEntries.size;
        V.activeOnlyBtn.textContent = V.activeEntries.size ? 'Show Active only (' + V.activeEntries.size + ')' : 'Show Active only';
        V.activeOnlyBtn.classList.toggle('on', V.activeOnly);
        V.activeOnlyBtn.setAttribute('aria-pressed', String(V.activeOnly));
        V.clearActiveBtn.disabled = !V.activeEntries.size;

        const canTrace = Boolean(entry && V.SIGNAL_ORIGIN_KINDS.indexOf(entry.kind) >= 0);
        V.signalStartBtn.disabled = !V.signal && !canTrace;
        V.signalStartBtn.textContent = V.signal ? '✕ Stop trace' : '⚡ Trace from selection';
        V.signalStartBtn.classList.toggle('on', Boolean(V.signal));
        V.signalGroup.classList.toggle('is-tracing', Boolean(V.signal));
        V.signalDirSelect.value = V.signalDirection;
        const count = V.signal && V.signal.propagation ? V.signal.propagation.steps.length : 0;
        V.signalPrevBtn.disabled = !V.signal || V.signal.step <= 0;
        V.signalNextBtn.disabled = !V.signal || V.signal.step >= count - 1;
        V.signalPlayBtn.disabled = !V.signal || count <= 1;
        V.signalPlayBtn.textContent = V.signal && V.signal.timer ? 'Pause' : 'Play';
        V.signalStepLabel.textContent = V.signal ? (count > 1 ? 'Step ' + V.signal.step + ' / ' + (count - 1) : 'No links') : '';

        const kindCounts = (V.visibleModel && V.signalGraph().kindCounts) || {};
        V.signalKindsWrap.textContent = '';
        (M.SIGNAL_KINDS || []).forEach(function (/** @type {any} */ kind) {
            const n = Number(kindCounts[kind.id]) || 0;
            const on = V.signalKinds.has(kind.id);
            const chip = V.mkButton(kind.label, function () {
                if (V.signalKinds.has(kind.id)) V.signalKinds.delete(kind.id);
                else V.signalKinds.add(kind.id);
                if (V.signal) V.recomputeSignal(false);
                else syncFocusBar();
            }, 'organism-signal-chip' + (on ? ' on' : ''), kind.title + ' (' + n + ' in this model)');
            chip.setAttribute('aria-pressed', String(on));
            chip.dataset.signalKind = kind.id;
            chip.disabled = n === 0;
            V.signalKindsWrap.append(chip);
        });
        syncFocusBanner();
    }

    /**
     * A row of an inspector list: a title, a small badge and a line under them.
     * @param {string} title @param {string} badge @param {string} sub @param {string} color @param {() => void} onClick
     */
    function hitRow(title, badge, sub, color, onClick) {
        const btn = V.mkButton('', onClick, 'organism-search-hit');
        if (color) btn.style.borderLeftColor = color;
        const top = V.mkEl('div', 'organism-hit-top');
        top.append(V.mkEl('span', 'organism-hit-title', title));
        if (badge) {
            const b = V.mkEl('span', 'organism-mini-badge', badge);
            if (color) {
                b.style.borderColor = color;
                b.style.color = color;
            }
            top.append(b);
        }
        btn.append(top);
        if (sub) btn.append(V.mkEl('div', 'organism-hit-sub', sub));
        return btn;
    }

    /** @param {string} moduleId @param {string=} functionId */
    function organOfModule(moduleId, functionId) {
        const anatomy = V.visibleModel && V.visibleModel.anatomy;
        const pinned = functionId && anatomy?.organGroups?.find(g => g.functionIds?.includes(functionId));
        if (pinned) return pinned;
        const organ = anatomy && anatomy.organs && anatomy.organs[moduleId];
        if (!organ || !organ.groupId) return null;
        return V.findOrgan(organ.groupId);
    }

    /** @param {any} group */
    function pinOrgan(group) {
        const focus = M.emptyFocus();
        (group.moduleIds || []).forEach(function (/** @type {string} */ id) { M.addToFocus(focus, V.visibleIdx, 'module', id); });
        for (const id of group.functionIds || []) M.addToFocus(focus, V.visibleIdx, 'function', id);
        V.pinFocus('Organ ' + group.name + ': ' + countLabel((group.moduleIds || []).length, 'module', 'modules'), focus);
    }

    /**
     * The actions every element that can be Active shares: mark it, add what it links to, trace a signal from it.
     * @param {{ kind: string, id: string }} entry
     */
    function focusActionRow(entry) {
        const row = V.mkEl('div', 'organism-action-row organism-focus-actions');
        const marked = V.isEntryActive(entry);
        const markBtn = V.mkButton(marked ? '★ Active' : '☆ Mark Active', function () {
            V.toggleActive(entry);
        }, 'arch-btn' + (marked ? ' on' : ''), 'Mark this element Active, or unmark it (Shortcut: A)');
        markBtn.dataset.organismControl = 'inspector-active-mark';
        row.append(markBtn);
        const linked = V.visibleModel ? M.linkedEntries(V.visibleModel, V.visibleIdx, entry) : [];
        const linkedBtn = V.mkButton('+ Linked (' + linked.length + ')', function () {
            V.addLinkedToActive(entry);
        }, 'arch-btn', 'Mark this element and the ' + linked.length + ' elements directly linked to it Active');
        linkedBtn.disabled = !linked.length;
        linkedBtn.dataset.organismControl = 'inspector-active-linked';
        row.append(linkedBtn);
        if (V.SIGNAL_ORIGIN_KINDS.indexOf(entry.kind) >= 0) {
            const tracing = Boolean(V.signal && V.signal.origin.kind === entry.kind && V.signal.origin.id === entry.id);
            const traceBtn = V.mkButton(tracing ? '✕ Stop trace' : '⚡ Trace signal', function () {
                if (tracing) V.stopSignal();
                else V.startSignal(entry);
            }, 'arch-btn' + (tracing ? ' on' : ''), 'Hide everything and light up, step by step, what this element reaches');
            traceBtn.dataset.organismControl = 'inspector-signal';
            row.append(traceBtn);
        }
        if (entry.kind === 'module') {
            const group = organOfModule(entry.id);
            if (group) {
                row.append(V.mkButton('Organ: ' + group.name, function () {
                    V.selectOrgan(group.id);
                }, 'arch-btn', 'Inspect the home organ'));
            }
        }
        return row;
    }

    /** The steps of the running signal, in the inspector. */
    function signalStepsSection() {
        if (!V.signal || !V.signal.propagation || !V.signalFrameCache) return null;
        const steps = V.signal.propagation.steps || [];
        const sec = V.mkSection('Signal steps', Math.max(0, steps.length - 1), true);
        if (steps.length <= 1) {
            sec.body.append(V.mkEl('p', 'arch-muted organism-tip', 'Nothing is reached over the chosen kinds of links. Turn on more kinds in the Signal bar, or trace what reaches this element instead.'));
            return sec.details;
        }
        const list = V.mkEl('div', 'organism-card-list');
        steps.forEach(function (/** @type {any} */ step, /** @type {number} */ i) {
            const names = [];
            (step.moduleIds || []).slice(0, 4).forEach(function (/** @type {string} */ id) { names.push(V.entryName({ kind: 'module', id: id })); });
            if (!names.length) (step.fileIds || []).slice(0, 4).forEach(function (/** @type {string} */ id) { names.push(V.entryName({ kind: 'file', id: id })); });
            const total = (step.moduleIds || []).length || (step.fileIds || []).length;
            const more = total > names.length ? ' +' + (total - names.length) : '';
            const kinds = Array.from(new Set((step.edges || []).map(function (/** @type {any} */ e) { return e.kind; }))).join(', ');
            const btn = hitRow(
                i === 0 ? 'Start' : 'Step ' + i,
                i === 0 ? '' : countLabel((step.moduleIds || []).length, 'module', 'modules'),
                names.join(', ') + more + (kinds ? ' · over ' + kinds : ''),
                i === V.signal.step ? '#f59e0b' : '',
                function () { V.setSignalStep(i); }
            );
            if (i === V.signal.step) btn.classList.add('is-current');
            list.append(btn);
        });
        sec.body.append(list);
        return sec.details;
    }

    /** @param {any} bus */
    function renderMessageBusInspector(bus) {
        if (!bus || !V.visibleIdx) return;
        const dark = V.isDark();
        const ps = M.protocolStyle('messageBus', dark);
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = ps.color;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', 'Project bus · logical routes');
        pill.style.borderColor = ps.color;
        pill.style.color = ps.color;
        head.append(pill);
        hero.append(head);
        hero.append(V.mkEl('h4', '', bus.displayName || bus.id));
        hero.append(V.mkEl('p', 'organism-hero-summary',
            'Publishers and subscribers share only a subject name, so no import shows these links. Each spoke joins a module that publishes or subscribes here.'));
        V.inspectorBody.append(hero);

        const brokers = V.participation().exchange.brokers.get(bus.id) || [];
        if (brokers.length) V.systemRows('External broker connections', brokers);
        else V.inspectorBody.append(V.mkEl('p', 'arch-muted', 'External broker address unknown. This hub groups project routes.'));
        const subjects = bus.subjects || [];
        V.whyHere(subjects.flatMap(topic => [...topic.publishers, ...topic.subscribers]
            .flatMap(site => M.messageFacts(site, topic, V.visibleIdx))));
        const members = M.busMembers(bus).filter(function (/** @type {any} */ m) { return V.visibleIdx.modulesById.has(m.moduleId); });
        V.inspectorBody.append(V.kpiGrid([
            { label: 'Subjects', value: String(subjects.length), color: ps.color },
            { label: 'Modules', value: String(members.length), color: ps.color },
            { label: 'Possible deliveries', value: M.formatCompactNumber((bus.deliveries || []).length), sub: 'publisher → subscriber', color: ps.color }
        ]));

        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('Show only what talks here', function () {
            const focus = M.emptyFocus();
            M.addToFocus(focus, V.visibleIdx, 'messageBus', bus.id);
            members.forEach(function (/** @type {any} */ m) { focus.moduleIds.add(m.moduleId); });
            V.pinFocus((bus.displayName || 'Bus') + ': ' + countLabel(members.length, 'module', 'modules'), focus);
        }, 'arch-btn organism-primary-btn', 'Hide every module that neither publishes nor subscribes on this bus'));
        V.inspectorBody.append(actions);

        const modSec = V.mkSection('Modules on this bus', members.length, true);
        const modList = V.mkEl('div', 'organism-card-list');
        members.sort(function (/** @type {any} */ a, /** @type {any} */ b) { return (b.publishes + b.subscribes) - (a.publishes + a.subscribes); })
            .forEach(function (/** @type {any} */ m) {
                const mod = V.visibleIdx.modulesById.get(m.moduleId);
                const organ = V.visibleModel.anatomy && V.visibleModel.anatomy.organs && V.visibleModel.anatomy.organs[m.moduleId];
                const pal = organ ? M.systemPalette(organ.system, dark) : null;
                modList.append(hitRow(mod.name, '↑' + m.publishes + ' ↓' + m.subscribes, mod.modulePath || '', pal ? pal.membrane : ps.color, function () {
                    V.selectAndInspect({ kind: 'module', id: mod.id, item: mod }, { focusCamera: true });
                }));
            });
        modSec.body.append(modList);
        V.inspectorBody.append(modSec.details);

        const subSec = V.mkSection('Subjects', subjects.length, true);
        const filter = /** @type {HTMLInputElement} */ (document.createElement('input'));
        filter.type = 'search';
        filter.className = 'organism-search-input organism-subject-filter';
        filter.placeholder = 'Filter subjects…';
        filter.setAttribute('aria-label', 'Filter subjects');
        const subList = V.mkEl('div', 'organism-card-list');
        function fill() {
            const q = filter.value.trim().toLowerCase();
            subList.textContent = '';
            const shown = subjects.filter(function (/** @type {any} */ sub) {
                return !q || String(sub.subject).toLowerCase().indexOf(q) >= 0 || String(sub.symbol || '').toLowerCase().indexOf(q) >= 0;
            });
            shown.slice(0, 150).forEach(function (/** @type {any} */ sub) {
                subList.append(hitRow(
                    sub.subject,
                    '↑' + (sub.publishers || []).length + ' ↓' + (sub.subscribers || []).length,
                    sub.symbol || '',
                    ps.color,
                    function () {
                        V.selectAndInspect({ kind: 'messageSubject', id: sub.id, item: Object.assign({}, sub, { busId: bus.id, busName: bus.displayName }) }, { focusCamera: false });
                    }
                ));
            });
            if (shown.length > 150) subList.append(V.mkEl('p', 'arch-muted organism-tip', (shown.length - 150) + ' more: narrow the filter to see them.'));
            if (!shown.length) subList.append(V.mkEl('p', 'arch-muted organism-tip', 'No subject matches.'));
        }
        filter.addEventListener('input', fill);
        fill();
        subSec.body.append(filter, subList);
        V.inspectorBody.append(subSec.details);
    }

    /** @param {any} subject a bus subject with `busId` @param {string|null} snapId */
    function renderMessageSubjectInspector(subject, snapId) {
        if (!subject || !V.visibleIdx) return;
        const dark = V.isDark();
        const ps = M.protocolStyle('messageBus', dark);
        const hero = V.mkEl('div', 'organism-hero-card');
        hero.style.borderLeftColor = ps.color;
        const head = V.mkEl('div', 'organism-sel-head');
        const pill = V.mkEl('span', 'organism-kind-pill', 'Subject' + (subject.busName ? ' · ' + subject.busName : ''));
        pill.style.borderColor = ps.color;
        pill.style.color = ps.color;
        head.append(pill);
        hero.append(head);
        hero.append(V.mkEl('h4', '', subject.subject));
        if (subject.symbol) hero.append(V.mkEl('div', 'arch-path', subject.symbol));
        V.inspectorBody.append(hero);

        const publishers = subject.publishers || [];
        const subscribers = subject.subscribers || [];
        const bus = (V.visibleModel.anatomy?.messageBuses || []).find(b => b.id === subject.busId);
        if (bus) {
            hero.append(V.exploreButton({ label: subject.subject, topic: subject.id, busId: bus.id, busName: bus.displayName }));
            V.renderSubjectLinks(bus, subject, snapId);
        }
        if (bus) V.whyHere([...publishers, ...subscribers].flatMap(site => M.messageEvidence(bus, subject, site, V.visibleIdx)));
        const actions = V.mkEl('div', 'organism-action-row');
        actions.append(V.mkButton('Show only its code', function () {
            const focus = M.emptyFocus();
            focus.busIds.add(subject.busId);
            publishers.concat(subscribers).forEach(function (/** @type {any} */ ep) {
                if (ep.functionId && V.visibleIdx.functionsById.has(ep.functionId)) M.addToFocus(focus, V.visibleIdx, 'function', ep.functionId);
                else if (V.visibleIdx.filesById.has(ep.fileId)) M.addToFocus(focus, V.visibleIdx, 'file', ep.fileId);
            });
            V.pinFocus('Subject ' + subject.subject + ': ' + countLabel(publishers.length, 'publisher', 'publishers') + ', ' + countLabel(subscribers.length, 'subscriber', 'subscribers'), focus);
        }, 'arch-btn organism-primary-btn', 'Hide everything except the code that publishes or subscribes to this subject, with the files and modules that hold it'));
        const busItem = V.entryItem({ kind: 'messageBus', id: subject.busId });
        if (busItem) {
            actions.append(V.mkButton('← ' + (subject.busName || 'Bus'), function () {
                V.selectAndInspect({ kind: 'messageBus', id: subject.busId, item: busItem }, { focusCamera: true });
            }, 'arch-btn', 'Back to the bus'));
        }
        V.inspectorBody.append(actions);

        /** @param {string} title @param {any[]} endpoints */
        function endpointSection(title, endpoints) {
            const sec = V.mkSection(title, endpoints.length, true);
            if (!endpoints.length) {
                sec.body.append(V.mkEl('p', 'arch-muted organism-tip', 'None found in this repository: the other side may live outside it.'));
            }
            const list = V.mkEl('div', 'organism-card-list');
            endpoints.forEach(function (/** @type {any} */ ep) {
                const mod = V.visibleIdx.modulesById.get(ep.moduleId);
                const fn = ep.functionId ? V.visibleIdx.functionsById.get(ep.functionId) : null;
                const wrap = V.mkEl('div', 'organism-content-hit');
                wrap.append(hitRow(
                    fn ? (fn.qualifiedName || fn.name) : String(ep.filePath || '').split('/').pop() || '',
                    mod ? mod.name : '',
                    (ep.filePath || '') + ':' + (ep.line || 1) + (ep.snippet ? '  ' + ep.snippet : ''),
                    ps.color,
                    function () {
                        if (fn) V.selectAndInspect({ kind: 'function', id: fn.id, item: fn }, { focusCamera: true });
                        else {
                            const file = V.visibleIdx.filesById.get(ep.fileId);
                            if (file) V.selectAndInspect({ kind: 'file', id: file.id, item: file }, { focusCamera: true });
                        }
                    }
                ));
                wrap.append(V.mkButton('↗', function () {
                    V.openSource(ep.filePath, ep.line || 1, undefined, snapId);
                }, 'arch-btn organism-btn-xs', 'Open this line in the editor'));
                list.append(wrap);
            });
            sec.body.append(list);
            return sec.details;
        }
        V.renderMessageLinks((site, topic) => site.role !== 'subscribe' && topic.id === subject.id);
        V.inspectorBody.append(endpointSection('Publishers', publishers));
        V.inspectorBody.append(endpointSection('Subscribers', subscribers));
    }
})(window['MVOrganismView'], window['MVOrganism'], window['MVArchitecture']);
