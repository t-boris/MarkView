// Distance-based level of detail: which file cells, function organelles and file-to-file vessels are
// drawn, and where.
(function (/** @type {any} */ S, M) {
    'use strict';

    const P = S.parts;
    const { isDarkTheme, buildOrganicCurve, buildDashedCapillary } = S.kit;

    function highlightsModule(h) {
        return h && h.moduleId && (h.excite > 0.1 || h.wait > 0.1 || h.hasError);
    }

    function collectHighlights(set, playback) {
        if (!playback || !playback.targetHighlights) return;
        Object.keys(playback.targetHighlights).forEach(function (k) {
            const h = playback.targetHighlights[k];
            if (highlightsModule(h)) set.add(h.moduleId);
        });
    }

    function activeHighlightModuleIds(ctx) {
        /** @type {Set<string>} */
        const set = new Set();
        const comparison = ctx.comparisonState;
        if (comparison) {
            collectHighlights(set, comparison.runA);
            collectHighlights(set, comparison.runB);
        } else if (ctx.playbackState) {
            collectHighlights(set, ctx.playbackState);
        }
        return set.size ? set : null;
    }

    /** What one pass of the level of detail looks at. */
    function lodView(ctx) {
        const selModId = P.getSelectedModuleId(ctx);
        const activeInside = P.isInsideModeActive(ctx);
        const activeMods = activeHighlightModuleIds(ctx);
        const position = ctx.camera.position;
        const lod = M.computeLOD(
            { x: position.x, y: position.y, z: position.z },
            ctx.model,
            ctx.layout,
            selModId,
            { maxFileCells: P.LIMITS.files, maxFunctionCells: P.LIMITS.functions, maxFileVessels: 320, activeModuleIds: activeMods }
        );
        return {
            selModId, activeInside, lod,
            isPeel: ctx.shellMode === 'peel',
            inFile: activeInside && (ctx.drillLevel === 'file' || ctx.drillLevel === 'function')
        };
    }

    /** Everything that changes what the pass would draw; an unchanged signature skips it. */
    function lodSignature(ctx, view) {
        const lod = view.lod;
        const drill = [ctx.shellMode, ctx.drillLevel, ctx.insideModuleId || '', ctx.insideFileId || '', ctx.insideFunctionId || ''];
        const layer = String(ctx.baseLayerVisibility && ctx.baseLayerVisibility.activeLayer || 'all');
        return drill.concat([
            ctx.showSoloShell ? '1' : '0', ctx.diffChangedOnly ? '1' : '0', Boolean(ctx.revisionDiff),
            view.selModId, layer, ctx.focusVersion,
            lod.showFileIds.size, lod.showFunctionIds.size, lod.showFileDepIds.size,
            Array.from(lod.showFileIds).slice(0, 8).join(',')
        ]).join('|');
    }

    function completeView(ctx, view) {
        view.dark = isDarkTheme();
        view.organsMap = (ctx.model.anatomy && ctx.model.anatomy.organs) || {};
        const inModule = view.activeInside && ctx.drillLevel === 'module' && ctx.insideModuleId;
        const insideModEntry = inModule ? ctx.organMeshes.get(ctx.insideModuleId) : null;
        view.insideCenter = insideModEntry ? insideModEntry.tf.position : null;
        view.layerFiltered = P.isLayerFiltered(ctx);
    }

    /**
     * Update distance-based LOD: populates double-membrane living file cells (cytoplasm + outer
     * lipid-bilayer halo), function organelles, and file-to-file vessels only for close or selected organs.
     * @param {any} ctx
     * @param {boolean=} force
     */
    function updateLOD(ctx, force) {
        if (!ctx.model || !ctx.idx) return;
        const now = performance.now();
        if (!force && now - ctx.lastLodCheckMs < 140) return;
        ctx.lastLodCheckMs = now;

        const view = lodView(ctx);
        const sig = lodSignature(ctx, view);
        if (!force && sig === ctx.lastLodSignature) return;
        ctx.lastLodSignature = sig;
        completeView(ctx, view);

        const files = lodFiles(ctx, view);
        ctx.activeFileList = files;
        writeFileCells(ctx, view, files);
        const functions = lodFunctions(ctx, view, files);
        ctx.activeFnList = functions;
        writeOrganelles(ctx, view, functions);
        // Expand file-to-file vessels for the Inside Module view, a peeled module, or closely approached organs
        rebuildFileVessels(ctx, view, files);
        P.applyLayerEmphasisToStaticMeshes(ctx);
    }

    /** At File or Function level the focused file is the shell outline itself: only its functions are inside. */
    function lodFiles(ctx, view) {
        if (view.inFile) return [];
        if (view.activeInside && ctx.insideModuleId) return insideModuleFiles(ctx);
        return overviewFiles(ctx, view);
    }

    function insideModuleFiles(ctx) {
        const modFiles = ctx.idx.filesByModule.get(ctx.insideModuleId) || [];
        return modFiles.filter(function (f) {
            if (ctx.focusSet && !M.focusAllowsFile(ctx.focusSet, f)) return false;
            if (!P.isDiffFiltered(ctx)) return true;
            const fd = P.fileDiffOf(ctx, f);
            return Boolean(fd && fd.status !== 'unchanged');
        }).slice(0, P.LIMITS.files);
    }

    /** The modules whose file cells Peel reveals: the selected one, else the largest visible ones. */
    function peeledModuleIds(ctx, view) {
        if (!view.isPeel) return new Set();
        if (view.selModId) return new Set([view.selModId]);
        const largest = (ctx.model.modules || []).filter(function (m) {
            return !view.layerFiltered || Boolean(ctx.baseLayerVisibility.moduleActive[m.id]);
        }).slice().sort(function (a, b) {
            return (b.loc || 0) - (a.loc || 0);
        }).slice(0, 8);
        return new Set(largest.map(function (m) { return m.id; }));
    }

    function overviewFiles(ctx, view) {
        const peeled = peeledModuleIds(ctx, view);
        /** @type {any[]} */ const files = [];
        (ctx.model.files || []).forEach(function (file) {
            const forcedByPeel = peeled.has(file.moduleId);
            // A file the focus set names is shown inside its shell at any distance.
            const forcedByFocus = Boolean(ctx.focusSet && ctx.focusSet.fileIds.has(file.id));
            const wanted = view.lod.showFileIds.has(file.id) || forcedByPeel || forcedByFocus;
            if (wanted && files.length < P.LIMITS.files && overviewAllowsFile(ctx, view, file)) files.push(file);
        });
        return files;
    }

    function overviewAllowsFile(ctx, view, file) {
        if (ctx.focusSet && !M.focusAllowsFile(ctx.focusSet, file)) return false;
        if (P.isDiffFiltered(ctx)) {
            const fd = P.fileDiffOf(ctx, file);
            if (!fd || fd.status === 'unchanged') return false;
        }
        return layerAllowsModule(ctx, view, file.moduleId);
    }

    /** Hide the cells of modules excluded by the active layer filter or the isolated neighbourhood. */
    function layerAllowsModule(ctx, view, moduleId) {
        if (view.layerFiltered && !ctx.baseLayerVisibility.moduleActive[moduleId]) return false;
        const visibility = ctx.layerVisibility;
        return !(visibility.isFiltered && !visibility.moduleActive[moduleId] && moduleId !== view.selModId);
    }

    function lodFileTransform(ctx, view, file) {
        if (view.activeInside && ctx.drillLevel === 'module' && ctx.moduleInteriorFileTransforms.has(file.id)) {
            return ctx.moduleInteriorFileTransforms.get(file.id);
        }
        const raw = P.nodeTransform(ctx, file, 'file');
        return view.activeInside && view.insideCenter ? M.expandInteriorTransform(raw, view.insideCenter, 1.40, 1.32) : raw;
    }

    function writeFileCells(ctx, view, files) {
        for (let i = 0; i < files.length; i++) {
            writeFileCell(ctx, view, files[i], i);
        }
        P.commitInstances(ctx.inst.file, files.length);
        P.refreshInstancedBounds(ctx.inst.file);
        P.commitInstances(ctx.inst.fileMembrane, files.length);
        P.refreshInstancedBounds(ctx.inst.fileMembrane);
    }

    function writeFileCell(ctx, view, file, i) {
        const { dummy, tmpColor } = ctx;
        const tf = lodFileTransform(ctx, view, file);
        const seed = M.hashString(file.id);
        const rx = (seed % 100) * 0.06;
        const ry = ((seed >>> 5) % 100) * 0.06;
        const fDiff = P.fileDiffOf(ctx, file);

        // Inner cytoplasm + nucleus body
        dummy.position.set(tf.position.x, tf.position.y, tf.position.z);
        dummy.rotation.set(rx, ry, 0);
        dummy.scale.setScalar(tf.radius * 0.86);
        dummy.updateMatrix();
        ctx.inst.file.setMatrixAt(i, dummy.matrix);
        const pal = M.languagePalette(file.language, view.dark);
        tmpColor.set(P.diffColor(fDiff, view.dark) || pal.membrane);
        ctx.inst.file.setColorAt(i, tmpColor);

        // Outer translucent lipid-bilayer cell membrane halo (tinted with diff status or the enclosing organ system)
        dummy.scale.setScalar(tf.radius * 1.24);
        dummy.updateMatrix();
        ctx.inst.fileMembrane.setMatrixAt(i, dummy.matrix);
        const oa = view.organsMap[file.moduleId];
        const haloCol = oa ? M.systemPalette(oa.system, view.dark).rim : pal.rim;
        tmpColor.set(P.diffColor(fDiff, view.dark) || haloCol);
        ctx.inst.fileMembrane.setColorAt(i, tmpColor);
    }

    function lodFunctions(ctx, view, files) {
        if (view.inFile && ctx.insideFileId) return insideFileFunctions(ctx);
        if (view.activeInside && ctx.insideModuleId) return insideModuleFunctions(ctx, files);
        return overviewFunctions(ctx, view);
    }

    function insideFileFunctions(ctx) {
        const fileFns = ctx.idx.functionsByFile.get(ctx.insideFileId) || [];
        return fileFns.filter(function (fn) {
            const focused = fn.id === ctx.insideFunctionId;
            if (ctx.focusSet && !focused && !M.focusAllowsFunction(ctx.focusSet, fn)) return false;
            if (!P.isDiffFiltered(ctx)) return true;
            const fnDiff = P.functionDiffOf(ctx, fn.id);
            return !(fnDiff && fnDiff.status === 'unchanged' && !focused);
        }).slice(0, P.LIMITS.functions);
    }

    /** Whether the focus set and the diff filter keep a function. */
    function scopeAllowsFunction(ctx, fn) {
        if (ctx.focusSet && !M.focusAllowsFunction(ctx.focusSet, fn)) return false;
        if (!P.isDiffFiltered(ctx)) return true;
        const fnDiff = P.functionDiffOf(ctx, fn.id);
        return !(fnDiff && fnDiff.status === 'unchanged');
    }

    /**
     * At Module level, compact preview nuclei inside each file cell keep file interiors alive
     * without crowding or stealing file clicks (picking puts file cells first at Module level).
     */
    function insideModuleFunctions(ctx, files) {
        const visibleFileIds = new Set(files.map(function (f) { return f.id; }));
        const modFns = ctx.idx.functionsByModule.get(ctx.insideModuleId) || [];
        return modFns.filter(function (fn) {
            return visibleFileIds.has(fn.fileId) && scopeAllowsFunction(ctx, fn);
        }).slice(0, P.LIMITS.functions);
    }

    function overviewFunctions(ctx, view) {
        /** @type {any[]} */ const functions = [];
        (ctx.model.functions || []).forEach(function (fn) {
            if (!wantsFunction(ctx, view, fn) || functions.length >= P.LIMITS.functions) return;
            if (scopeAllowsFunction(ctx, fn) && layerAllowsModule(ctx, view, fn.moduleId)) functions.push(fn);
        });
        return functions;
    }

    /** Close enough to see, peeled open, or named by the focus set. */
    function wantsFunction(ctx, view, fn) {
        const forcedByPeel = view.isPeel && view.selModId && fn.moduleId === view.selModId;
        const forcedByFocus = Boolean(ctx.focusSet && ctx.focusSet.functionIds.has(fn.id));
        return view.lod.showFunctionIds.has(fn.id) || forcedByPeel || forcedByFocus;
    }

    /** A nucleus on the small sphere inside its file cell. */
    function previewTransform(ctx, fn) {
        const fTf = ctx.moduleInteriorFileTransforms.get(fn.fileId);
        const fileFns = ctx.idx.functionsByFile.get(fn.fileId) || [fn];
        const fni = Math.max(0, fileFns.indexOf(fn));
        const center = fTf ? fTf.position : { x: 0, y: 0, z: 0 };
        const cellRadius = fTf ? fTf.radius : 0.6;
        return {
            position: orbitPosition(center, cellRadius * 0.42, fni, Math.max(1, fileFns.length)),
            radius: Math.max(0.09, Math.min(0.24, cellRadius * 0.24))
        };
    }

    /** The place of item `index` of `count` spread over a sphere. */
    function orbitPosition(center, radius, index, count) {
        const phi = Math.acos(1 - (2 * (index + 0.5)) / count);
        const th = Math.PI * (1 + Math.sqrt(5)) * index;
        return {
            x: center.x + Math.sin(phi) * Math.cos(th) * radius,
            y: center.y + Math.cos(phi) * radius,
            z: center.z + Math.sin(phi) * Math.sin(th) * radius
        };
    }

    function lodFunctionTransform(ctx, view, fn) {
        if (view.inFile && ctx.fileInteriorFnTransforms.has(fn.id)) return ctx.fileInteriorFnTransforms.get(fn.id);
        if (view.activeInside && ctx.drillLevel === 'module' && ctx.moduleInteriorFileTransforms.has(fn.fileId)) {
            return previewTransform(ctx, fn);
        }
        const raw = P.nodeTransform(ctx, fn, 'function');
        return view.activeInside && view.insideCenter ? M.expandInteriorTransform(raw, view.insideCenter, 1.40, 1.38) : raw;
    }

    function organelleColor(ctx, view, fn) {
        const changed = P.diffColor(P.functionDiffOf(ctx, fn.id), view.dark);
        if (changed) return changed;
        const palFn = M.languagePalette(fn.language, view.dark);
        return fn.isEntryPoint ? '#78ffea' : palFn.rim;
    }

    /** Populate visible function organelles (InstancedMesh). */
    function writeOrganelles(ctx, view, functions) {
        const { dummy, tmpColor } = ctx;
        for (let j = 0; j < functions.length; j++) {
            const fn = functions[j];
            const tfFn = lodFunctionTransform(ctx, view, fn);
            dummy.position.set(tfFn.position.x, tfFn.position.y, tfFn.position.z);
            dummy.rotation.set(0, (M.hashString(fn.enclosingType || fn.id) % 314) * 0.02, 0);
            dummy.scale.setScalar(tfFn.radius);
            dummy.updateMatrix();
            ctx.inst.fn.setMatrixAt(j, dummy.matrix);
            tmpColor.set(organelleColor(ctx, view, fn));
            ctx.inst.fn.setColorAt(j, tmpColor);
        }
        P.commitInstances(ctx.inst.fn, functions.length);
        P.refreshInstancedBounds(ctx.inst.fn);
    }

    function rebuildFileVessels(ctx, view, files) {
        P.clearGroup(ctx, ctx.groups.fileVessel, false);
        ctx.fileVesselObjects.clear();
        if (view.inFile) return;
        const visible = new Set(files.map(function (f) { return f.id; }));
        let added = 0;
        (ctx.model.fileDependencies || []).forEach(function (dep) {
            if (added >= 420) return;
            const srcF = ctx.idx.filesById.get(dep.sourceFileId);
            const dstF = ctx.idx.filesById.get(dep.targetFileId);
            if (!srcF || !dstF || !showsDependency(ctx, view, dep, { srcF, dstF, visible })) return;
            buildFileVessel(ctx, view, dep, { srcF, dstF });
            added += 1;
        });
    }

    function showsDependency(ctx, view, dep, ends) {
        const { srcF, dstF, visible } = ends;
        const inScope = view.activeInside && ctx.insideModuleId
            ? bothInModule(ends, ctx.insideModuleId)
            : overviewShowsDependency(ctx, view, dep, ends);
        if (!inScope) return false;
        return !(P.isDiffFiltered(ctx) && (!visible.has(srcF.id) || !visible.has(dstF.id)));
    }

    function bothInModule(ends, moduleId) {
        return ends.srcF.moduleId === moduleId && ends.dstF.moduleId === moduleId;
    }

    function overviewShowsDependency(ctx, view, dep, ends) {
        const active = ctx.baseLayerVisibility.moduleActive;
        if (view.layerFiltered && (!active[ends.srcF.moduleId] || !active[ends.dstF.moduleId])) return false;
        const forcedByPeel = view.isPeel && view.selModId && bothInModule(ends, view.selModId);
        return Boolean(view.lod.showFileDepIds.has(dep.id) || forcedByPeel);
    }

    function fileVesselMesh(ctx, view, curve, inferred) {
        const THREE = ctx.THREE;
        const { dark, activeInside } = view;
        if (inferred) return buildDashedCapillary(THREE, curve, dark ? 0x9ce2ff : 0x267599, activeInside ? 0.85 : 0.72);
        const g = new THREE.TubeGeometry(curve, 14, activeInside ? 0.064 : 0.048, 6, false);
        const m = new THREE.MeshPhongMaterial({
            color: dark ? 0x62f2e0 : 0x0d8a7e,
            emissive: dark ? 0x125e57 : 0x073b36,
            transparent: true,
            opacity: activeInside ? 0.88 : 0.78,
            depthWrite: false
        });
        return new THREE.Mesh(g, m);
    }

    function buildFileVessel(ctx, view, dep, ends) {
        const tfA = lodFileTransform(ctx, view, ends.srcF);
        const tfB = lodFileTransform(ctx, view, ends.dstF);
        const curve = buildOrganicCurve(ctx.THREE, tfA.position, tfB.position, { seedKey: dep.id, bowScale: 0.25, undulate: false });
        const isInferred = dep.confidence === 'inferred';
        const obj = fileVesselMesh(ctx, view, curve, isInferred);
        obj.userData = { hitKind: 'fileDependency', id: dep.id, item: dep };
        ctx.groups.fileVessel.add(obj);
        ctx.fileVesselObjects.set(dep.id, { obj, dep, curve, isInferred });
    }

    Object.assign(P, { updateLOD, orbitPosition });
})(window['MVOrganismScene'] = window['MVOrganismScene'] || {}, window['MVOrganism']);
