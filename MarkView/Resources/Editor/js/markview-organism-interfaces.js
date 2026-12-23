// Code Organism: the interfaces shown on the Shell Outline of a drilled-into module, file or function (DEC-021).
(function (O) {
    'use strict';

    const {
        anatomyChannelMap, resolveVesselChannel, securityControlsForModule, protocolStyle, classifyChannelInfo,
        analyzeChannelSecurityAndInterfaces, mergeControlsUnique, directionLabel
    } = O;

    /** A drilled file, or a function inside it, with the file's module. */
    function fileScope(idx, file, fn) {
        return { mod: file ? idx.modulesById.get(file.moduleId) || null : null, file: file, fn: fn };
    }

    /** The module, file and function the scope names, with the parents of the deepest one. */
    function interfaceScope(idx, scopeKind, scopeId) {
        if (scopeKind === 'module') return { mod: idx.modulesById.get(scopeId) || null, file: null, fn: null };
        if (scopeKind === 'file') return fileScope(idx, idx.filesById.get(scopeId) || null, null);
        if (scopeKind !== 'function') return { mod: null, file: null, fn: null };
        const fn = idx.functionsById.get(scopeId) || null;
        return fileScope(idx, fn ? idx.filesById.get(fn.fileId) || null : null, fn);
    }

    function securityLookups(anatomy) {
        const sec = (anatomy && anatomy.security) || null;
        const ctrlById = new Map();
        ((sec && sec.controls) || []).forEach(function (c) { ctrlById.set(c.id, c); });
        const assessByExId = new Map();
        ((sec && sec.boundaryAssessments) || []).forEach(function (a) { assessByExId.set(a.exchangeId, a); });
        return { ctrlById: ctrlById, assessByExId: assessByExId };
    }

    /** True the first time a port ID is asked for. */
    function claimPort(list, id) {
        if (list.seenIds.has(id)) return false;
        list.seenIds.add(id);
        return true;
    }

    /** The guards of an external boundary and how well it is protected. */
    function exchangeProtection(list, ex) {
        const lookups = list.lookups;
        const assessment = lookups.assessByExId.get(ex.id) || null;
        const guardCtrls = assessment
            ? (assessment.controlIds || []).map(function (cid) { return lookups.ctrlById.get(cid); }).filter(Boolean)
            : list.modSec.controls;
        return {
            status: assessment ? assessment.status : (guardCtrls.length ? 'protected' : 'partial'),
            controls: guardCtrls,
            gapSummary: assessment ? assessment.gapSummary : null
        };
    }

    function exchangeReason(list, ex) {
        return ex.summary || ('External ' + (ex.direction || 'boundary') + ' interface connecting ' + list.mod.name + ' with ' + ex.peerName + '.');
    }

    /** The exchange's evidence that lies in the drilled file. */
    function evidenceInFile(file, ex) {
        if (!file) return [];
        return (ex.evidence || []).filter(function (ev) { return ev.filePath === file.filePath; });
    }

    /** Where an external port opens: the drilled file's evidence when there is some, else the exchange's. */
    function exchangeLocation(ex, fileEvidence) {
        const firstEv = fileEvidence[0] || (ex.evidence && ex.evidence[0]) || null;
        return {
            sourcePath: firstEv ? firstEv.filePath : null,
            line: firstEv ? (firstEv.line || 1) : 1,
            evidence: fileEvidence.length ? fileEvidence : (ex.evidence || [])
        };
    }

    function pushExchangePort(list, ex, found) {
        const { mod, file } = list;
        const ps = protocolStyle(ex.transport, list.dark);
        const protection = exchangeProtection(list, ex);
        const location = exchangeLocation(ex, found.fileEvidence);
        const dataFormat = ex.dataFormat || ps.label;
        list.ports.push({
            id: found.id,
            portKind: 'externalBoundary',
            title: ex.peerName,
            subtitle: directionLabel(ex.direction, '⇄ Bidirectional') + ' · ' + dataFormat,
            direction: ex.direction || 'bidirectional',
            protocol: ps.id,
            protocolLabel: ps.label,
            dataFormat: dataFormat,
            color: ps.color,
            reason: exchangeReason(list, ex),
            securityStatus: protection.status,
            securityControls: protection.controls,
            gapSummary: protection.gapSummary,
            sourcePath: location.sourcePath,
            line: location.line,
            moduleId: mod.id,
            fileId: file ? file.id : null,
            relatedExchangeId: ex.id,
            relatedVesselId: null,
            relatedEntryPointId: null,
            evidence: location.evidence
        });
    }

    /** External Boundary Interfaces touching this module (or citing this file). */
    function addExchangePort(list, ex) {
        const { mod, file, ports } = list;
        const connected = (ex.connectedModuleIds || []).indexOf(mod.id) >= 0;
        if (!connected) return;
        const fileEvidence = evidenceInFile(file, ex);
        if (file && fileEvidence.length === 0 && ports.length >= 6) return;
        const id = 'iface:ext:' + ex.id;
        if (!claimPort(list, id)) return;
        pushExchangePort(list, ex, { id: id, fileEvidence: fileEvidence });
    }

    /** The status of an interface that stays inside the application. */
    function internalStatus(controls) {
        return controls.length ? 'protected' : 'internal';
    }

    /** Where a channel port opens: its first evidence line, else `fallbackPath`. */
    function channelLocation(evidence, fallbackPath) {
        const firstEv = (evidence && evidence[0]) || null;
        return {
            sourcePath: firstEv ? firstEv.sourceFilePath : fallbackPath,
            line: firstEv ? (firstEv.line || 1) : 1
        };
    }

    /** Whether an entry point lies in the drilled file and, for a function, names that function. */
    function entryPointInScope(list, ep) {
        const { file, fn } = list;
        if (file && ep.filePath !== file.filePath) return false;
        return !(fn && ep.functionId && ep.functionId !== fn.id && ep.name !== fn.qualifiedName && ep.name !== fn.name);
    }

    /** Public Entry Points on this module / file. */
    function addEntryPointPort(list, ep) {
        const { mod, file, dark } = list;
        const line = ep.line || 1;
        if (!entryPointInScope(list, ep)) return;
        const id = 'iface:ep:' + ep.id;
        if (!claimPort(list, id)) return;
        list.ports.push({
            id: id,
            portKind: 'entryPoint',
            title: ep.name,
            subtitle: '◎ Entry Interface · ' + (ep.kind || 'entry'),
            direction: 'inbound',
            protocol: 'inProcess',
            protocolLabel: 'Entry Point',
            dataFormat: ep.kind || 'callable entry',
            color: dark ? '#5efce8' : '#0b8f82',
            reason: 'Exposed entry point into ' + (file ? file.name : mod.name) + ' where execution or user/request workflows begin.',
            securityStatus: internalStatus(list.modSec.controls),
            securityControls: list.modSec.controls,
            gapSummary: null,
            sourcePath: ep.filePath,
            line: line,
            moduleId: mod.id,
            fileId: file ? file.id : null,
            relatedExchangeId: null,
            relatedVesselId: null,
            relatedEntryPointId: ep.id,
            evidence: [{ filePath: ep.filePath, line: line, snippet: ep.name }]
        });
    }

    /** How a file channel reads from the drilled file's side. */
    function fileChannelText(list, peerFile, isOut) {
        const { file, dark } = list;
        if (isOut) {
            return {
                title: '→ ' + peerFile.name,
                subtitle: 'Calls / uses ',
                direction: 'outbound',
                color: dark ? '#ff9d47' : '#c9560a',
                reason: file.name + ' depends on ' + peerFile.name + ' (' + peerFile.filePath + ') to delegate behavior or types.'
            };
        }
        return {
            title: '← ' + peerFile.name,
            subtitle: 'Called by ',
            direction: 'inbound',
            color: dark ? '#38d9ff' : '#0c8ab8',
            reason: peerFile.name + ' invokes or imports ' + file.name + ' as a module interface.'
        };
    }

    function addFileChannelPort(list, dep) {
        const { mod, file } = list;
        const isOut = dep.sourceFileId === file.id;
        const peerFile = list.idx.filesById.get(isOut ? dep.targetFileId : dep.sourceFileId);
        if (!peerFile) return;
        const id = 'iface:fdep:' + dep.id;
        if (!claimPort(list, id)) return;
        const location = channelLocation(dep.evidence, peerFile.filePath);
        const evidence = dep.evidence || [];
        const peerModSec = securityControlsForModule(list.model, peerFile.moduleId);
        const combinedCtrls = mergeControlsUnique(list.modSec.controls, peerModSec.controls);
        const text = fileChannelText(list, peerFile, isOut);
        list.ports.push({
            id: id,
            portKind: 'fileChannel',
            title: text.title,
            subtitle: text.subtitle + peerFile.name + ' (' + (evidence.length || 1) + ' refs)',
            direction: text.direction,
            protocol: 'inProcess',
            protocolLabel: dep.confidence === 'inferred' ? 'Type / Call Ref' : 'Direct Import / Call',
            dataFormat: peerFile.language || 'source',
            color: text.color,
            reason: text.reason,
            securityStatus: internalStatus(combinedCtrls),
            securityControls: combinedCtrls,
            gapSummary: null,
            sourcePath: location.sourcePath,
            line: location.line,
            moduleId: mod.id,
            fileId: peerFile.id,
            relatedExchangeId: null,
            relatedVesselId: dep.id,
            relatedVesselKind: 'fileDependency',
            relatedEntryPointId: null,
            evidence: evidence
        });
    }

    /** File-level Communication Channel Ports. */
    function addFileChannelPorts(list) {
        const file = list.file;
        const fDeps = (list.model.fileDependencies || []).filter(function (d) {
            return d.sourceFileId === file.id || d.targetFileId === file.id;
        });
        fDeps.slice(0, 10).forEach(function (dep) { addFileChannelPort(list, dep); });
    }

    function vesselDirection(ch, isOut) {
        if (ch && ch.isBidirectional) return 'bidirectional';
        return isOut ? 'outbound' : 'inbound';
    }

    /** The text of a module channel as seen from the drilled module. */
    function moduleChannelText(list, peerMod, isOut, channel) {
        const { mod } = list;
        const { ch, chInfo } = channel;
        const traffic = isOut
            ? (mod.name + ' sends ' + chInfo.badgeLabel + ' traffic to ' + peerMod.name + '.')
            : (peerMod.name + ' connects into ' + mod.name + ' via ' + chInfo.badgeLabel + '.');
        return {
            title: (isOut ? '→ ' : '← ') + peerMod.name,
            subtitle: chInfo.style.symbol + ' ' + chInfo.badgeLabel + (ch && ch.isBidirectional ? ' · ⇄' : ''),
            traffic: traffic
        };
    }

    function addModuleChannelPort(list, v, chMap) {
        const { mod, model, dark } = list;
        const isOut = v.sourceModuleId === mod.id;
        const peerMod = list.idx.modulesById.get(isOut ? v.targetModuleId : v.sourceModuleId);
        if (!peerMod) return;
        const ch = resolveVesselChannel(v, model, chMap);
        const chInfo = classifyChannelInfo(v, ch, dark);
        const id = 'iface:vessel:' + v.id;
        if (!claimPort(list, id)) return;
        const chanSec = analyzeChannelSecurityAndInterfaces(v, 'vessel', model, list.idx, dark);
        const location = channelLocation(v.evidence, null);
        const text = moduleChannelText(list, peerMod, isOut, { ch: ch, chInfo: chInfo });
        list.ports.push({
            id: id,
            portKind: 'moduleChannel',
            title: text.title,
            subtitle: text.subtitle,
            direction: vesselDirection(ch, isOut),
            protocol: chInfo.protocol,
            protocolLabel: chInfo.badgeLabel,
            dataFormat: (ch && ch.payloadLabel) || chInfo.kindLabel,
            color: chInfo.style.color,
            reason: text.traffic + ' ' + chanSec.securitySummary,
            securityStatus: chanSec.securityStatus,
            securityControls: chanSec.controls,
            gapSummary: chanSec.gapSummary,
            sourcePath: location.sourcePath,
            line: location.line,
            moduleId: mod.id,
            peerModuleId: peerMod.id,
            relatedExchangeId: null,
            relatedVesselId: v.id,
            relatedVesselKind: 'vessel',
            relatedEntryPointId: null,
            evidence: v.evidence || []
        });
    }

    /** Module-level Communication Channel Ports: runtime channels first, then by referenced lines. */
    function addModuleChannelPorts(list) {
        const { model, dark } = list;
        const chMap = anatomyChannelMap(model);
        const vessels = (list.idx.vesselsByModule.get(list.mod.id) || []).slice().sort(function (a, b) {
            const ca = classifyChannelInfo(a, resolveVesselChannel(a, model, chMap), dark);
            const cb = classifyChannelInfo(b, resolveVesselChannel(b, model, chMap), dark);
            if (ca.isStaticImport !== cb.isStaticImport) return ca.isStaticImport ? 1 : -1;
            return (b.distinctLineCount || 0) - (a.distinctLineCount || 0);
        });
        vessels.slice(0, 10).forEach(function (v) { addModuleChannelPort(list, v, chMap); });
    }

    /**
     * Collect all clickable Interfaces displayed on the Shell Outline when drilled into a Module, File, or Function (DEC-021).
     * Combines External I/O Boundaries, Public Entry Points, and Runtime/File Communication Channels with their Security posture.
     * @param {any} model
     * @param {any} idx
     * @param {'module'|'file'|'function'} scopeKind
     * @param {string} scopeId
     * @param {boolean=} isDark
     */
    function collectUnitInterfaces(model, idx, scopeKind, scopeId, isDark) {
        if (!model || !idx || !scopeId) return [];
        const anatomy = model.anatomy || null;
        const lookups = securityLookups(anatomy);
        const { mod, file, fn } = interfaceScope(idx, scopeKind, scopeId);
        if (!mod) return [];

        const list = {
            model: model, idx: idx, mod: mod, file: file, fn: fn, lookups: lookups,
            dark: isDark !== false,
            modSec: securityControlsForModule(model, mod.id),
            /** @type {any[]} */ ports: [],
            /** @type {Set<string>} */ seenIds: new Set()
        };

        ((anatomy && anatomy.externalExchanges) || []).forEach(function (ex) { addExchangePort(list, ex); });
        (mod.entryPoints || []).forEach(function (ep) { addEntryPointPort(list, ep); });
        if (file) addFileChannelPorts(list);
        else addModuleChannelPorts(list);

        return list.ports.slice(0, 16);
    }

    Object.assign(O, { collectUnitInterfaces: collectUnitInterfaces });
})(window['MVOrganism']);
