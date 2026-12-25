// Code Organism: the model narrowed to one folder of the repository (DEC-011).
(function (O) {
    'use strict';

    const { normalizePath, isPathInFolder } = O;

    function scopedModules(model, folder, moduleIdsWithFiles) {
        return (model.modules || []).filter(function (m) {
            return isPathInFolder(m.modulePath, folder) || moduleIdsWithFiles.has(m.id);
        }).map(function (m) {
            const entryPoints = (m.entryPoints || []).filter(function (ep) {
                return isPathInFolder(ep.filePath, folder);
            });
            return Object.assign({}, m, { entryPoints: entryPoints });
        });
    }

    /** A vessel between two kept modules, narrowed to the evidence that lies inside the folder; null drops it. */
    function scopedVessel(v, moduleIds, folder) {
        if (!moduleIds.has(v.sourceModuleId) || !moduleIds.has(v.targetModuleId)) return null;
        if (!v.evidence || !v.evidence.length) return v;
        const scopedEvidence = v.evidence.filter(function (ev) {
            return isPathInFolder(ev.sourceFilePath, folder) &&
                isPathInFolder(ev.targetFilePath, folder);
        });
        if (!scopedEvidence.length) return null;
        const distinctKeys = new Set(scopedEvidence.map(function (ev) {
            return ev.sourceFilePath + ':' + ev.line + '->' + ev.targetFilePath;
        }));
        return Object.assign({}, v, {
            evidence: scopedEvidence,
            distinctLineCount: distinctKeys.size || v.distinctLineCount
        });
    }

    function addFileToReport(reports, f) {
        const lang = f.language || 'other';
        let rep = reports.get(lang);
        if (!rep) {
            rep = { language: lang, precision: f.precision || 'filesOnly', fileCount: 0, functionCount: 0, parsedFileCount: 0 };
            reports.set(lang, rep);
        }
        rep.fileCount += 1;
        if (f.isParsed) rep.parsedFileCount += 1;
        if (f.precision === 'filesAndFunctions') rep.precision = 'filesAndFunctions';
    }

    /** Re-aggregate language reports for the scoped files/functions. */
    function scopedLanguageReports(files, functions) {
        /** @type {Map<string, any>} */
        const reports = new Map();
        files.forEach(function (f) { addFileToReport(reports, f); });
        functions.forEach(function (fn) {
            const rep = reports.get(fn.language || 'other');
            if (rep) rep.functionCount += 1;
        });
        return Array.from(reports.values()).sort(function (a, b) {
            return b.fileCount - a.fileCount || a.language.localeCompare(b.language);
        });
    }

    function scopedOrgans(organs, moduleIds) {
        /** @type {Record<string, any>} */
        const keptOrgans = {};
        if (organs) {
            Object.keys(organs).forEach(function (mId) {
                if (moduleIds.has(mId)) keptOrgans[mId] = organs[mId];
            });
        }
        return keptOrgans;
    }

    function scopedExchanges(exchanges, moduleIds) {
        return (exchanges || []).filter(function (ex) {
            return (ex.connectedModuleIds || []).some(function (id) { return moduleIds.has(id); });
        }).map(function (ex) {
            return Object.assign({}, ex, {
                connectedModuleIds: (ex.connectedModuleIds || []).filter(function (id) { return moduleIds.has(id); })
            });
        });
    }

    // Keep identity and placement. The full group's summary may refer to an excluded entry.
    function scopedGroupEvidence(evidence, scope) {
        return evidence && Object.assign({}, evidence, {
            fileIds: evidence.fileIds.filter(id => scope.fileIds.has(id)),
            manifestPaths: evidence.manifestPaths.filter(path => isPathInFolder(path, scope.folder)),
            entryPointIds: evidence.entryPointIds.filter(id => scope.entryPointIds.has(id)),
            responsibility: null
        });
    }

    function scopedGroups(groups, scope) {
        return (groups || []).map(function (group) {
            const moduleIds = (group.moduleIds || []).filter(id => scope.moduleIds.has(id));
            const fileIds = group.fileIds ? group.fileIds.filter(id => scope.fileIds.has(id)) : undefined;
            const evidence = scopedGroupEvidence(group.evidence, scope);
            const next = Object.assign({}, group, { moduleIds, evidence });
            if (fileIds !== undefined) next.fileIds = fileIds;
            return next;
        }).filter(function (group) {
            return group.moduleIds.length > 0 || (group.fileIds && group.fileIds.length > 0);
        });
    }

    function scopedBus(bus, moduleIds) {
        /** @param {any} ep */
        function kept(ep) { return moduleIds.has(ep.moduleId); }
        const subjects = (bus.subjects || []).map(function (subject) {
            return Object.assign({}, subject, {
                publishers: (subject.publishers || []).filter(kept),
                subscribers: (subject.subscribers || []).filter(kept)
            });
        }).filter(function (subject) { return subject.publishers.length + subject.subscribers.length > 0; });
        return Object.assign({}, bus, {
            subjects: subjects,
            deliveries: (bus.deliveries || []).filter(function (d) {
                return moduleIds.has(d.sourceModuleId) && moduleIds.has(d.targetModuleId);
            }),
            moduleIds: (bus.moduleIds || []).filter(function (id) { return moduleIds.has(id); })
        });
    }

    /** `scope` names what survived: folder, fileIds, moduleIds and entryPointIds. */
    function scopedAnatomy(anatomy, scope) {
        const moduleIds = scope.moduleIds;
        const keptChannels = (anatomy.channels || []).filter(function (ch) {
            return moduleIds.has(ch.sourceModuleId) && moduleIds.has(ch.targetModuleId);
        });
        const keptFlows = (anatomy.vitalFlows || []).filter(function (fl) {
            return (fl.involvedModuleIds || []).some(function (id) { return moduleIds.has(id); });
        });
        const keptBuses = (anatomy.messageBuses || []).map(function (bus) { return scopedBus(bus, moduleIds); })
            .filter(function (bus) { return bus.moduleIds.length > 0; });
        return Object.assign({}, anatomy, {
            organs: scopedOrgans(anatomy.organs, moduleIds),
            channels: keptChannels,
            vitalFlows: keptFlows,
            externalExchanges: scopedExchanges(anatomy.externalExchanges, moduleIds),
            organGroups: scopedGroups(anatomy.organGroups, scope),
            messageBuses: keptBuses
        });
    }

    function scopedModel(model, folder) {
        const keptFiles = (model.files || []).filter(function (f) {
            return isPathInFolder(f.filePath, folder);
        });
        const keptFileIds = new Set(keptFiles.map(function (f) { return f.id; }));
        const keptModules = scopedModules(model, folder, new Set(keptFiles.map(function (f) { return f.moduleId; })));
        const keptModuleIds = new Set(keptModules.map(function (m) { return m.id; }));

        const keptFunctions = (model.functions || []).filter(function (fn) {
            return keptFileIds.has(fn.fileId) || isPathInFolder(fn.filePath, folder);
        });

        // Dependencies only survive if BOTH endpoints belong to the selected folder scope (DEC-011).
        const keptFileDeps = (model.fileDependencies || []).filter(function (dep) {
            return keptFileIds.has(dep.sourceFileId) && keptFileIds.has(dep.targetFileId);
        });
        const keptVessels = (model.moduleVessels || []).map(function (v) { return scopedVessel(v, keptModuleIds, folder); })
            .filter(Boolean);
        const languageReports = scopedLanguageReports(keptFiles, keptFunctions);

        const scope = {
            folder: folder,
            fileIds: keptFileIds,
            moduleIds: keptModuleIds,
            entryPointIds: new Set(keptModules.flatMap(m => m.entryPoints.map(ep => ep.id)))
        };
        return Object.assign({}, model, {
            modules: keptModules,
            files: keptFiles,
            functions: keptFunctions,
            fileDependencies: keptFileDeps,
            moduleVessels: keptVessels,
            anatomy: model.anatomy ? scopedAnatomy(model.anatomy, scope) : null,
            languageReports: languageReports
        });
    }

    /**
     * Filter an organism model to a folder scope while preserving exact saved
     * repository coordinates in `layout` (REQ-002, REQ-003, DEC-011).
     * @param {any} model
     * @param {any} layout
     * @param {string|null|undefined} folderPath
     */
    function filterModelByFolder(model, layout, folderPath) {
        const normalizedFolder = normalizePath(folderPath);
        if (!model || !normalizedFolder) {
            return {
                model: model || null,
                layout: layout || null,
                filtered: false,
                folderPath: null
            };
        }

        // Preserve exact repository map coordinates in layout without mutating them (REQ-003, DEC-011).
        return {
            model: scopedModel(model, normalizedFolder),
            layout: layout || null,
            filtered: true,
            folderPath: normalizedFolder
        };
    }

    Object.assign(O, { filterModelByFolder: filterModelByFolder });
})(window['MVOrganism']);
