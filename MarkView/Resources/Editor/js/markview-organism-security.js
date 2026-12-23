// Code Organism: the protection posture of a channel and the interfaces linked to it (DEC-019, DEC-021).
(function (O) {
    'use strict';

    const { securityControlsForModule, resolveVesselChannel, protocolStyle } = O;

    const BOUNDARY_PROTOCOLS = ['bridge', 'httpRpc', 'grpc', 'ipcQueue', 'messageBus', 'storage'];

    /**
     * Merge two security control lists without duplicates.
     * @param {any[]} a
     * @param {any[]} b
     */
    function mergeControlsUnique(a, b) {
        /** @type {any[]} */ const out = [];
        /** @type {Set<string>} */ const seen = new Set();
        (a || []).concat(b || []).forEach(function (c) {
            if (c && c.id && !seen.has(c.id)) {
                seen.add(c.id);
                out.push(c);
            }
        });
        return out;
    }

    /**
     * The arrow and word for an exchange direction.
     * @param {string} direction
     * @param {string} otherwise used for a direction that is neither inbound nor outbound
     */
    function directionLabel(direction, otherwise) {
        if (direction === 'inbound') return '↘ Inbound';
        return direction === 'outbound' ? '↗ Outbound' : otherwise;
    }

    /** The modules at both ends of a channel. */
    function channelEndpoints(vessel, kind, idx) {
        let srcModId = vessel.sourceModuleId;
        let dstModId = vessel.targetModuleId;
        if (kind === 'fileDependency') {
            const sf = idx.filesById.get(vessel.sourceFileId);
            const df = idx.filesById.get(vessel.targetFileId);
            srcModId = sf ? sf.moduleId : vessel.sourceModuleId;
            dstModId = df ? df.moduleId : vessel.targetModuleId;
        }
        return {
            srcModId: srcModId,
            dstModId: dstModId,
            srcMod: srcModId ? idx.modulesById.get(srcModId) : null,
            dstMod: dstModId ? idx.modulesById.get(dstModId) : null
        };
    }

    /** Controls and boundary assessments of both ends, each listed once. */
    function endpointSecurity(model, ends) {
        const srcModId = ends.srcModId, dstModId = ends.dstModId;
        const srcSec = srcModId ? securityControlsForModule(model, srcModId) : { controls: [], assessments: [] };
        const dstSec = dstModId && dstModId !== srcModId ? securityControlsForModule(model, dstModId) : { controls: [], assessments: [] };

        /** @type {any[]} */ const assessments = [];
        /** @type {Set<string>} */ const seenAssess = new Set();
        (srcSec.assessments || []).concat(dstSec.assessments || []).forEach(function (a) {
            if (a && a.exchangeId && !seenAssess.has(a.exchangeId)) {
                seenAssess.add(a.exchangeId);
                assessments.push(a);
            }
        });
        return { controls: mergeControlsUnique(srcSec.controls, dstSec.controls), assessments: assessments };
    }

    function guardedPosture(controls, assessments, crossesTrust) {
        const hasPartial = assessments.some(function (a) { return a.status === 'partial'; });
        const status = hasPartial && crossesTrust ? 'partial' : 'protected';
        return {
            securityStatus: status,
            securityLabel: status === 'protected'
                ? ('Protected · ' + controls.length + (controls.length === 1 ? ' guard' : ' guards'))
                : ('Partial Protection · ' + controls.length + ' guards'),
            securitySummary: 'Guarded by ' + controls.slice(0, 3).map(function (c) { return c.title; }).join(', ') +
                (controls.length > 3 ? (' (+' + (controls.length - 3) + ' more)') : '') + '.',
            gapSummary: null
        };
    }

    function exposedPosture(assessments) {
        const expNames = assessments.filter(function (a) { return a.status === 'exposed'; }).map(function (a) { return a.peerName; });
        const firstExp = assessments.find(function (a) { return a.status === 'exposed' && a.gapSummary; });
        return {
            securityStatus: 'exposed',
            securityLabel: 'Touches Exposed Boundary',
            securitySummary: 'Connected to unguarded external boundary: ' + expNames.join(', ') + '.',
            gapSummary: firstExp ? firstExp.gapSummary : 'Add input validation, authentication, or boundary checks on this path.'
        };
    }

    /**
     * @param {{ controls: any[], assessments: any[] }} security
     * @param {string} proto
     * @param {boolean} dark
     */
    function channelPosture(security, proto, dark) {
        const controls = security.controls, assessments = security.assessments;
        const hasExposed = assessments.some(function (a) { return a.status === 'exposed'; });
        const crossesTrust = BOUNDARY_PROTOCOLS.indexOf(proto) >= 0;

        if (controls.length > 0 && !hasExposed) return guardedPosture(controls, assessments, crossesTrust);
        if (hasExposed) return exposedPosture(assessments);
        if (crossesTrust) {
            return {
                securityStatus: 'partial',
                securityLabel: 'Cross-Boundary · No Direct Guard',
                securitySummary: 'Crosses a ' + protocolStyle(proto, dark).label + ' boundary with no statically detected guard on either endpoint module.',
                gapSummary: 'Verify schema validation, auth/origin checks, or transport security on this channel.'
            };
        }
        return {
            securityStatus: 'internal',
            securityLabel: 'Internal Trust Boundary',
            securitySummary: 'Direct in-process call inside the local process boundary.',
            gapSummary: null
        };
    }

    function viaModuleName(hits, ends) {
        const srcMod = ends.srcMod, dstMod = ends.dstMod;
        if (hits.source && hits.target) return (srcMod ? srcMod.name : '') + ' & ' + (dstMod ? dstMod.name : '');
        if (hits.source) return srcMod ? srcMod.name : 'Source';
        return dstMod ? dstMod.name : 'Target';
    }

    /** @param {{ ends: any, assessments: any[], dark: boolean }} context */
    function exchangeInterface(ex, hits, context) {
        const ps = protocolStyle(ex.transport, context.dark);
        const assess = context.assessments.find(function (a) { return a.exchangeId === ex.id; }) || null;
        const firstEv = ex.evidence && ex.evidence[0];
        return {
            id: ex.id,
            kind: 'externalExchange',
            item: ex,
            title: ex.peerName,
            subtitle: directionLabel(ex.direction, '⇄ I/O') + ' · ' + (ex.dataFormat || ps.label),
            viaModule: viaModuleName(hits, context.ends),
            color: ps.color,
            securityStatus: assess ? assess.status : null,
            sourcePath: firstEv ? firstEv.filePath : null,
            line: firstEv ? (firstEv.line || 1) : 1
        };
    }

    function entryPointInterface(ep, mod, dark) {
        return {
            id: ep.id,
            kind: 'entryPoint',
            item: Object.assign({ moduleId: mod.id }, ep),
            title: ep.name,
            subtitle: '◎ Entry Interface · ' + (ep.kind || 'entry'),
            viaModule: mod.name,
            color: dark ? '#5efce8' : '#0b8f82',
            securityStatus: null,
            sourcePath: ep.filePath,
            line: ep.line || 1
        };
    }

    /** Which ends of the channel the exchange touches. */
    function exchangeHits(ex, ends) {
        const mods = ex.connectedModuleIds || [];
        return {
            source: ends.srcModId && mods.indexOf(ends.srcModId) >= 0,
            target: ends.dstModId && mods.indexOf(ends.dstModId) >= 0
        };
    }

    /** Directly related External Interfaces & Entry Points, so the user can jump straight to them. */
    function relatedInterfaces(model, context) {
        const ends = context.ends;
        /** @type {any[]} */ const interfaces = [];
        /** @type {Set<string>} */ const seenIf = new Set();
        const add = function (key, build) {
            if (seenIf.has(key)) return;
            seenIf.add(key);
            interfaces.push(build());
        };
        const exchanges = (model.anatomy && model.anatomy.externalExchanges) || [];
        exchanges.forEach(function (ex) {
            const hits = exchangeHits(ex, ends);
            if (!hits.source && !hits.target) return;
            add('ex:' + ex.id, function () { return exchangeInterface(ex, hits, context); });
        });

        [ends.srcMod, ends.dstMod].forEach(function (m) {
            if (!m) return;
            (m.entryPoints || []).slice(0, 4).forEach(function (ep) {
                add('ep:' + ep.id, function () { return entryPointInterface(ep, m, context.dark); });
            });
        });
        return interfaces;
    }

    function unknownChannelSecurity() {
        return {
            securityStatus: 'internal',
            securityLabel: 'Internal Channel',
            securitySummary: 'In-process internal dependency inside the application trust boundary.',
            gapSummary: null,
            controls: [],
            boundaryAssessments: [],
            interfaces: []
        };
    }

    /**
     * Analyze security protection posture and linked interfaces for ANY selected channel (`vessel` or `fileDependency`) (DEC-021).
     * @param {any} vessel
     * @param {'vessel'|'fileDependency'} kind
     * @param {any} model
     * @param {any} idx
     * @param {boolean=} isDark
     */
    function analyzeChannelSecurityAndInterfaces(vessel, kind, model, idx, isDark) {
        const dark = isDark !== false;
        if (!vessel || !model || !idx) return unknownChannelSecurity();

        const ends = channelEndpoints(vessel, kind, idx);
        const ch = kind === 'vessel' ? resolveVesselChannel(vessel, model) : null;
        const proto = ch ? ch.primaryProtocol : 'inProcess';
        const security = endpointSecurity(model, ends);
        const posture = channelPosture(security, proto, dark);

        return {
            securityStatus: posture.securityStatus,
            securityLabel: posture.securityLabel,
            securitySummary: posture.securitySummary,
            gapSummary: posture.gapSummary,
            controls: security.controls,
            boundaryAssessments: security.assessments,
            interfaces: relatedInterfaces(model, { ends: ends, assessments: security.assessments, dark: dark })
        };
    }

    Object.assign(O, {
        mergeControlsUnique: mergeControlsUnique,
        directionLabel: directionLabel,
        analyzeChannelSecurityAndInterfaces: analyzeChannelSecurityAndInterfaces
    });
})(window['MVOrganism']);
