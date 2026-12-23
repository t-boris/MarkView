// Code Organism: ranked search over the organism and the metrics of one module (DEC-016).
(function (O) {
    'use strict';

    const {
        systemPalette, languagePalette, protocolStyle, formatCompactNumber, SECURITY_CATEGORY_META,
        anatomyChannelMap, resolveVesselChannel
    } = O;

    /**
     * Scores `text` against the lowercase query `q`: 0 when it does not match.
     * @param {string} q
     */
    function matcher(q) {
        /** @param {string} text @param {number} base */
        return function matchScore(text, base) {
            const lower = String(text || '').toLowerCase();
            if (!lower) return 0;
            if (lower === q) return base + 100;
            if (lower.indexOf(q) === 0) return base + 60;
            const idxPos = lower.indexOf(q);
            if (idxPos >= 0) return base + Math.max(5, 36 - Math.min(30, idxPos));
            return 0;
        };
    }

    function moduleHit(mod, organsMap, matchScore) {
        const oa = organsMap[mod.id];
        const pal = oa ? systemPalette(oa.system, true) : languagePalette(mod.primaryLanguage, true);
        const palL = oa ? systemPalette(oa.system, false) : languagePalette(mod.primaryLanguage, false);
        const role = oa && oa.organRole;
        const s = Math.max(
            matchScore(mod.name, 90),
            matchScore(mod.modulePath, 75),
            matchScore(role, 70),
            matchScore(pal.label, 65)
        );
        if (!(s > 0)) return null;
        return {
            kind: 'module',
            id: mod.id,
            title: mod.name,
            subtitle: (role ? role + ' · ' : '') + formatCompactNumber(mod.loc) + ' LOC',
            badge: pal.label,
            colorDark: pal.membrane,
            colorLight: palL.membrane,
            score: s + Math.min(10, Math.log2(1 + (mod.loc || 0))),
            item: mod
        };
    }

    function directionGlyph(direction) {
        if (direction === 'inbound') return '↘ In';
        return direction === 'outbound' ? '↗ Out' : '⇄ I/O';
    }

    function exchangeHit(ex, matchScore) {
        const ps = protocolStyle(ex.transport, true);
        const psL = protocolStyle(ex.transport, false);
        const s = Math.max(
            matchScore(ex.peerName, 92),
            matchScore(ex.dataFormat, 82),
            matchScore(ex.summary, 62),
            matchScore(ps.label, 60)
        );
        if (!(s > 0)) return null;
        return {
            kind: 'externalExchange',
            id: ex.id,
            title: ex.peerName,
            subtitle: ex.dataFormat || ex.summary || ps.label,
            badge: directionGlyph(ex.direction),
            colorDark: ps.color,
            colorLight: psL.color,
            score: s,
            item: ex
        };
    }

    function securityHit(ctrl, matchScore) {
        const meta = SECURITY_CATEGORY_META[ctrl.category] || SECURITY_CATEGORY_META.perimeterIsolation;
        const s = Math.max(
            matchScore(ctrl.title, 88),
            matchScore(ctrl.threatMitigated, 80),
            matchScore(meta.label, 72),
            matchScore('security', 68)
        );
        if (!(s > 0)) return null;
        return {
            kind: 'securityControl',
            id: ctrl.id,
            title: meta.icon + ' ' + ctrl.title,
            subtitle: ctrl.threatMitigated,
            badge: 'Security',
            colorDark: meta.colorDark,
            colorLight: meta.colorLight,
            score: s,
            item: ctrl
        };
    }

    function fileHit(file, matchScore) {
        const s = Math.max(matchScore(file.name, 55), matchScore(file.filePath, 42));
        if (!(s > 0)) return null;
        const pal = languagePalette(file.language, true);
        const palL = languagePalette(file.language, false);
        return {
            kind: 'file',
            id: file.id,
            title: file.name,
            subtitle: file.filePath + ' · ' + (file.loc || 0) + ' LOC',
            badge: pal.label,
            colorDark: pal.membrane,
            colorLight: palL.membrane,
            score: s,
            item: file
        };
    }

    function functionHit(fn, matchScore) {
        const s = Math.max(
            matchScore(fn.name, 48),
            matchScore(fn.qualifiedName, 44),
            matchScore(fn.enclosingType, 34)
        );
        if (!(s > 0)) return null;
        const pal = languagePalette(fn.language, true);
        const palL = languagePalette(fn.language, false);
        const line = fn.sourceLocation && fn.sourceLocation.line;
        return {
            kind: 'function',
            id: fn.id,
            title: fn.qualifiedName || fn.name,
            subtitle: (fn.filePath || '') + (line ? ':' + line : ''),
            badge: 'fn',
            colorDark: pal.rim,
            colorLight: palL.rim,
            score: s,
            item: fn
        };
    }

    /** The groups searched, in the order their hits are listed when scores and titles are equal. */
    function searchHits(model, matchScore) {
        const anatomy = model.anatomy || {};
        const organsMap = anatomy.organs || {};
        const controls = (anatomy.security && anatomy.security.controls) || [];
        return [].concat(
            (model.modules || []).map(function (mod) { return moduleHit(mod, organsMap, matchScore); }),
            (anatomy.externalExchanges || []).map(function (ex) { return exchangeHit(ex, matchScore); }),
            // Security controls (DEC-019)
            controls.map(function (ctrl) { return securityHit(ctrl, matchScore); }),
            (model.files || []).map(function (file) { return fileHit(file, matchScore); }),
            (model.functions || []).map(function (fn) { return functionHit(fn, matchScore); })
        ).filter(Boolean);
    }

    /**
     * Fast ranked search across modules, external I/O boundaries, files, and functions (DEC-016).
     * @param {any} model
     * @param {string} query
     * @param {number=} limit
     * @returns {Array<{ kind: string, id: string, title: string, subtitle: string, badge: string, colorDark: string, colorLight: string, score: number, item: any }>}
     */
    function searchOrganism(model, query, limit) {
        const q = String(query || '').trim().toLowerCase();
        if (!model || !q) return [];
        const maxResults = Math.max(1, Number(limit) || 24);
        const hits = searchHits(model, matcher(q));
        hits.sort(function (a, b) {
            if (b.score !== a.score) return b.score - a.score;
            return a.title.localeCompare(b.title);
        });
        return hits.slice(0, maxResults);
    }

    function moduleMembers(mod, idx) {
        if (!idx) return { files: [], fns: [], vessels: [] };
        return {
            files: idx.filesByModule.get(mod.id) || [],
            fns: idx.functionsByModule.get(mod.id) || [],
            vessels: idx.vesselsByModule.get(mod.id) || []
        };
    }

    /** The module's links split by direction, each list heaviest first. */
    function moduleTraffic(mod, model, vessels) {
        const chMap = anatomyChannelMap(model);
        /** @type {any[]} */ const inVessels = [];
        /** @type {any[]} */ const outVessels = [];
        let inLines = 0;
        let outLines = 0;
        vessels.forEach(function (v) {
            const ch = resolveVesselChannel(v, model, chMap);
            const lines = Number(v.distinctLineCount) || (v.evidence ? v.evidence.length : 1) || 1;
            const entry = { vessel: v, channel: ch, lines: lines };
            if (ch && ch.isBidirectional) {
                inVessels.push(entry);
                outVessels.push(entry);
                inLines += lines;
                outLines += lines;
            } else if (v.sourceModuleId === mod.id) {
                outVessels.push(entry);
                outLines += lines;
            } else {
                inVessels.push(entry);
                inLines += lines;
            }
        });
        inVessels.sort(function (a, b) { return b.lines - a.lines; });
        outVessels.sort(function (a, b) { return b.lines - a.lines; });
        return { inVessels: inVessels, outVessels: outVessels, inLines: inLines, outLines: outLines };
    }

    function moduleLanguageMix(files) {
        /** @type {Map<string, number>} */ const langLoc = new Map();
        let modFileLoc = 0;
        files.forEach(function (f) {
            const lang = f.language || 'unknown';
            const l = Math.max(1, Number(f.loc) || 0);
            modFileLoc += l;
            langLoc.set(lang, (langLoc.get(lang) || 0) + l);
        });
        const denomLang = Math.max(1, modFileLoc);
        return Array.from(langLoc.entries())
            .map(function (pair) {
                return { language: pair[0], loc: pair[1], percent: Math.round((pair[1] / denomLang) * 100) };
            })
            .sort(function (a, b) { return b.loc - a.loc; });
    }

    /** The external exchanges and vital flows the module takes part in. */
    function moduleInvolvement(mod, anatomy) {
        const known = anatomy || {};
        return {
            exchanges: (known.externalExchanges || []).filter(function (ex) {
                return (ex.connectedModuleIds || []).indexOf(mod.id) >= 0;
            }),
            flows: (known.vitalFlows || []).filter(function (fl) {
                return (fl.involvedModuleIds || []).indexOf(mod.id) >= 0;
            })
        };
    }

    /**
     * Compute rich architectural metrics for one module (for the right-hand System Inspector).
     * @param {any} mod
     * @param {any} model
     * @param {any} idx
     */
    function computeModuleMetrics(mod, model, idx) {
        const modules = (model && model.modules) || [];
        const totalAppLoc = Math.max(1, modules.reduce(function (acc, m) { return acc + (Number(m.loc) || 0); }, 0));
        const members = moduleMembers(mod, idx);
        const files = members.files;
        const traffic = moduleTraffic(mod, model, members.vessels);
        const inLines = traffic.inLines;
        const outLines = traffic.outLines;
        const languageMix = moduleLanguageMix(files);
        const involvement = moduleInvolvement(mod, model && model.anatomy);

        const totalTraffic = Math.max(1, inLines + outLines);
        return {
            totalAppLoc: totalAppLoc,
            locSharePct: Math.max(0.1, Math.round(((Number(mod.loc) || 0) / totalAppLoc) * 1000) / 10),
            fileCount: files.length,
            functionCount: members.fns.length,
            inVessels: traffic.inVessels,
            outVessels: traffic.outVessels,
            inDegree: traffic.inVessels.length,
            outDegree: traffic.outVessels.length,
            inLines: inLines,
            outLines: outLines,
            inSharePct: Math.round((inLines / totalTraffic) * 100),
            outSharePct: Math.round((outLines / totalTraffic) * 100),
            languageMix: languageMix,
            exchanges: involvement.exchanges,
            flows: involvement.flows,
            entryPoints: mod.entryPoints || [],
            largestFiles: files.slice().sort(function (a, b) { return (b.loc || 0) - (a.loc || 0); }).slice(0, 5)
        };
    }

    Object.assign(O, {
        searchOrganism: searchOrganism,
        computeModuleMetrics: computeModuleMetrics
    });
})(window['MVOrganism']);
