// Code Organism: the cascade a stimulated organ or external boundary sends through the channels (DEC-013, DEC-014).
(function (O) {
    'use strict';

    const { resolveVesselChannel, protocolStyle } = O;
    const { createSignal, bumpExcite, considerStep, moduleName, packet, exchangeLabel, exchangeFields, boundaryStep, signalResult } = O.physiology;

    const MAX_DEPTH = 4;

    /** @typedef {{ to: string, vesselId: string|null, transport: string, payloadLabel: string, sourcePath: string|null, line: number|null }} Edge */

    /**
     * @param {Map<string, Edge[]>} map
     * @param {string} key
     * @param {Edge} edge
     */
    function appendEdge(map, key, edge) {
        let list = map.get(key);
        if (!list) { list = []; map.set(key, list); }
        list.push(edge);
    }

    /**
     * @param {string} to
     * @param {{ vesselId: string|null, transport: string, payloadLabel: string, sourcePath: string|null, line: number|null }} link
     * @returns {Edge}
     */
    function edgeTo(to, link) {
        return { to: to, vesselId: link.vesselId, transport: link.transport, payloadLabel: link.payloadLabel, sourcePath: link.sourcePath, line: link.line };
    }

    /** Add a directed link once; a bidirectional one is also walkable backwards. */
    function addEdge(graph, link) {
        const src = link.src, dst = link.dst;
        if (!src || !dst || src === dst) return;
        const key = src + '->' + dst + ':' + (link.vesselId || link.transport);
        if (!graph.edgeDedup.has(key)) {
            graph.edgeDedup.add(key);
            appendEdge(graph.adj, src, edgeTo(dst, link));
            appendEdge(graph.revAdj, dst, edgeTo(src, link));
        }
        if (!link.bidir) return;
        const rKey = dst + '->' + src + ':' + (link.vesselId || link.transport);
        if (!graph.edgeDedup.has(rKey)) {
            graph.edgeDedup.add(rKey);
            appendEdge(graph.adj, dst, edgeTo(src, link));
        }
    }

    function channelLink(ch, vesselsById) {
        const v = ch.vesselId ? vesselsById.get(ch.vesselId) : null;
        const ev = v && v.evidence && v.evidence[0];
        return {
            src: ch.sourceModuleId,
            dst: ch.targetModuleId,
            vesselId: ch.vesselId || null,
            transport: ch.primaryProtocol || 'inProcess',
            payloadLabel: ch.payloadLabel || '',
            sourcePath: ev ? ev.sourceFilePath : null,
            line: ev ? ev.line : null,
            bidir: Boolean(ch.isBidirectional)
        };
    }

    function vesselLink(v, model, chMap) {
        const ch = resolveVesselChannel(v, model, chMap);
        const ev = v.evidence && v.evidence[0];
        return {
            src: v.sourceModuleId,
            dst: v.targetModuleId,
            vesselId: v.id,
            transport: (ch && ch.primaryProtocol) || 'inProcess',
            payloadLabel: (ch && ch.payloadLabel) || '',
            sourcePath: ev ? ev.sourceFilePath : null,
            line: ev ? ev.line : null,
            bidir: Boolean(ch && ch.isBidirectional)
        };
    }

    /** Build directed + bidirectional adjacency lists from anatomy.channels and model.moduleVessels. */
    function signalGraph(source) {
        const { anatomy, model, chMap } = source;
        const graph = {
            /** @type {Map<string, Edge[]>} */ adj: new Map(),
            /** @type {Map<string, Edge[]>} */ revAdj: new Map(),
            /** @type {Set<string>} */ edgeDedup: new Set()
        };
        const vessels = (model && model.moduleVessels) || [];
        const vesselsById = new Map();
        vessels.forEach(function (v) { vesselsById.set(v.id, v); });
        ((anatomy && anatomy.channels) || []).forEach(function (ch) { addEdge(graph, channelLink(ch, vesselsById)); });
        vessels.forEach(function (v) { addEdge(graph, vesselLink(v, model, chMap)); });
        return graph;
    }

    function reachModule(cascade, signal, moduleId, depth) {
        cascade.depthByMod.set(moduleId, depth);
        signal.moduleIds.add(moduleId);
        signal.cascaded.push(moduleId);
        cascade.queue.push(moduleId);
    }

    /** Only traverse strictly forward in BFS tree depth so cycles never loop. */
    function followEdge(cascade, signal, from, edge) {
        const d = cascade.depthByMod.get(from) || 0;
        const prevDepth = cascade.depthByMod.get(edge.to);
        // A converging parallel path at the next wave level is still a hop (strictly DAG, cycle-free).
        if (prevDepth !== undefined && prevDepth !== d + 1) return;
        if (prevDepth === undefined) reachModule(cascade, signal, edge.to, d + 1);
        cascade.hops.push({
            depth: d,
            from: from,
            to: edge.to,
            vesselId: edge.vesselId,
            transport: edge.transport,
            payloadLabel: edge.payloadLabel,
            sourcePath: edge.sourcePath,
            line: edge.line
        });
        if (edge.vesselId) signal.vesselIds.add(edge.vesselId);
    }

    /** A stimulated organ with no outgoing edges gets depth 1 retrograde feedback over reverse edges. */
    function neighborsOf(graph, moduleId, atRootOrgan) {
        let neighbors = (graph.adj.get(moduleId) || []).slice();
        if (!neighbors.length && atRootOrgan) {
            neighbors = (graph.revAdj.get(moduleId) || []).slice();
        }
        return neighbors.sort(function (a, b) { return String(a.to).localeCompare(String(b.to)); });
    }

    /** Deterministic BFS from the seeds up to `MAX_DEPTH` (strictly cycle-free). */
    function cascadeFrom(graph, seeds, signal) {
        const cascade = {
            /** @type {Map<string, number>} */ depthByMod: new Map(),
            /** @type {Array<{ depth: number, from: string, to: string, vesselId: string|null, transport: string, payloadLabel: string, sourcePath: string|null, line: number|null }>} */
            hops: [],
            /** @type {string[]} */ queue: []
        };
        seeds.modules.forEach(function (sm) {
            if (!sm || cascade.depthByMod.has(sm)) return;
            reachModule(cascade, signal, sm, 0);
        });

        let qHead = 0;
        while (qHead < cascade.queue.length) {
            const cur = cascade.queue[qHead++];
            const d = cascade.depthByMod.get(cur) || 0;
            if (d >= MAX_DEPTH) continue;
            const neighbors = neighborsOf(graph, cur, d === 0 && !seeds.exchange);
            neighbors.forEach(function (edge) { followEdge(cascade, signal, cur, edge); });
        }
        return cascade;
    }

    /** Outbound external exchanges attached to reached organs. */
    function terminalExchanges(cascade, reached) {
        const { signal, outboundByMod, stimulated } = reached;
        /** @type {Array<{ exchange: any, fromModId: string, depth: number }>} */
        const terminal = [];
        /** @type {Set<string>} */ const seenOutEx = new Set();
        signal.cascaded.forEach(function (mid) {
            const outList = outboundByMod.get(mid) || [];
            outList.forEach(function (ex) {
                if (stimulated && ex.id === stimulated.id && ex.direction === 'inbound') return;
                if (seenOutEx.has(ex.id + ':' + mid)) return;
                seenOutEx.add(ex.id + ':' + mid);
                terminal.push({ exchange: ex, fromModId: mid, depth: cascade.depthByMod.get(mid) || 0 });
            });
        });
        return terminal;
    }

    /** Split one cycle into equal stages: inbound wave, one per hop depth, outbound emissions. */
    function cascadeTiming(run) {
        const maxHopDepth = run.cascade.hops.reduce(function (mx, h) { return Math.max(mx, h.depth + 1); }, 0);
        const hasInboundStage = Boolean(run.stimulated && run.stimulated.direction !== 'outbound');
        const hasOutboundStage = run.terminal.length > 0;
        const totalStages = Math.max(1, (hasInboundStage ? 1 : 0) + maxHopDepth + (hasOutboundStage ? 1 : 0));
        const cycleDurationSec = Math.max(2.6, totalStages * 1.15);
        const phase = ((run.time % cycleDurationSec) + cycleDurationSec) % cycleDurationSec / cycleDurationSec;
        return {
            hasInboundStage: hasInboundStage,
            hasOutboundStage: hasOutboundStage,
            totalStages: totalStages,
            phase: phase,
            stageWidth: 1 / totalStages
        };
    }

    /** Keep the root stimulated organ/exchange visibly pulsing throughout the cascade. */
    function pulseRoot(run) {
        const { signal, stimulated } = run;
        const { phase, stageWidth } = run.timing;
        if (stimulated) {
            bumpExcite(signal.exchange, stimulated.id, 0.72 + 0.28 * Math.sin(phase * Math.PI * 2));
        }
        run.seedModules.forEach(function (sm) {
            bumpExcite(signal.organ, sm, phase < stageWidth * 1.5 ? 1.0 : 0.55);
        });
    }

    /** Stage 0: the inbound boundary wave of a stimulated external exchange. */
    function emitInboundWave(run) {
        const { signal, stimulated, seedModules } = run;
        const { phase, stageWidth } = run.timing;
        const ps = protocolStyle(stimulated.transport, true);
        const sEnd = Math.min(1, stageWidth * 1.25);
        if (!(phase <= sEnd)) return;
        const prog = Math.max(0, Math.min(1, phase / Math.max(0.05, sEnd)));
        seedModules.forEach(function (sm, sIdx) {
            signal.packets.push(packet(ps, Object.assign(exchangeFields(stimulated, ps, 'inbound'), {
                id: 'stim:in:' + stimulated.id + ':' + sIdx,
                flowId: 'stimulated',
                toModuleId: sm,
                progress: prog
            })));
            bumpExcite(signal.organ, sm, 0.4 + 0.6 * prog);
        });
        const firstEv = stimulated.evidence && stimulated.evidence[0];
        const crossing = { index: 0, direction: /** @type {'inbound'} */ ('inbound'), fromModuleId: null, toModuleId: seedModules[0] || null };
        considerStep(signal, Object.assign(boundaryStep(stimulated, ps, crossing), {
            actionLabel: 'Inbound: ' + exchangeLabel(stimulated, ps),
            sourcePath: firstEv ? firstEv.filePath : null,
            line: firstEv ? firstEv.line : null,
            flowTitle: 'Stimulated Boundary'
        }), 1.4 - prog * 0.2);
    }

    /** Internal BFS cascade hop number `hIdx`. */
    function emitHop(run, hop, hIdx) {
        const signal = run.signal;
        const { phase, stageWidth, hasInboundStage } = run.timing;
        const hopOffset = hasInboundStage ? 1 : 0;
        const startP = (hop.depth + hopOffset) * stageWidth;
        const endP = Math.min(1, startP + stageWidth * 1.22);
        if (!(phase >= startP && phase <= endP)) return;
        const prog = Math.max(0, Math.min(1, (phase - startP) / Math.max(0.05, endP - startP)));
        const ps = protocolStyle(hop.transport, true);
        const route = moduleName(run.model, hop.from) + ' → ' + moduleName(run.model, hop.to);
        signal.packets.push(packet(ps, {
            id: 'stim:hop:' + hIdx + ':' + hop.from + '->' + hop.to,
            flowId: 'stimulated',
            fromModuleId: hop.from,
            toModuleId: hop.to,
            vesselId: hop.vesselId,
            dataFormat: hop.payloadLabel || '',
            progress: prog,
            label: hop.payloadLabel || route
        }));
        bumpExcite(signal.organ, hop.from, 0.95 * (1 - prog * 0.55));
        bumpExcite(signal.organ, hop.to, 0.35 + 0.65 * prog);
        if (hop.vesselId) bumpExcite(signal.vessel, hop.vesselId, 1.0);
        considerStep(signal, {
            index: hop.depth + 1,
            isBoundary: false,
            boundaryDirection: null,
            fromModuleId: hop.from,
            toModuleId: hop.to,
            vesselId: hop.vesselId,
            transport: ps.id,
            actionLabel: ps.label + ': ' + route,
            sourcePath: hop.sourcePath,
            line: hop.line,
            flowTitle: 'Stimulated Signal'
        }, 1.2 - Math.abs(prog - 0.5));
    }

    function emitTerminal(run, item, outProg, oIdx) {
        const signal = run.signal;
        const ex = item.exchange;
        const ps = protocolStyle(ex.transport, true);
        signal.packets.push(packet(ps, Object.assign(exchangeFields(ex, ps, 'outbound'), {
            id: 'stim:out:' + ex.id + ':' + oIdx,
            flowId: 'stimulated',
            fromModuleId: item.fromModId,
            progress: outProg,
            intensity: 0.95
        })));
        bumpExcite(signal.organ, item.fromModId, 0.85 * (1 - outProg * 0.4));
        bumpExcite(signal.exchange, ex.id, 0.35 + 0.65 * outProg);
        const firstEv = ex.evidence && ex.evidence[0];
        const crossing = { index: run.timing.totalStages, direction: /** @type {'outbound'} */ ('outbound'), fromModuleId: item.fromModId, toModuleId: null };
        considerStep(signal, Object.assign(boundaryStep(ex, ps, crossing), {
            actionLabel: 'Outbound: ' + exchangeLabel(ex, ps),
            sourcePath: firstEv ? firstEv.filePath : null,
            line: firstEv ? firstEv.line : null,
            flowTitle: 'Stimulated Output'
        }), 1.0 - Math.abs(outProg - 0.5) * 0.4);
    }

    /** Final outbound external emissions from reached organs. */
    function emitTerminals(run) {
        const { phase, stageWidth, totalStages, hasOutboundStage } = run.timing;
        if (!hasOutboundStage) return;
        const outStart = Math.max(0.65, (totalStages - 1) * stageWidth - stageWidth * 0.15);
        if (!(phase >= outStart)) return;
        const outProg = Math.max(0, Math.min(1, (phase - outStart) / Math.max(0.05, 1 - outStart)));
        run.terminal.slice(0, 6).forEach(function (item, oIdx) { emitTerminal(run, item, outProg, oIdx); });
    }

    /**
     * Evaluate the cascade of the stimulated organ or external exchange at one instant.
     * @param {{ anatomy: any, model: any, chMap: any, exchangeById: Map<string, any>, outboundByMod: Map<string, any[]> }} source
     * @param {{ stimulatedId: string, activeFlowId: string, time: number }} request
     */
    function evaluateStimulation(source, request) {
        const signal = createSignal();
        const stimulated = source.exchangeById.get(request.stimulatedId) || null;
        const seedModules = stimulated
            ? (stimulated.connectedModuleIds || []).slice()
            : [request.stimulatedId];
        const cascade = cascadeFrom(signalGraph(source), { modules: seedModules, exchange: stimulated }, signal);
        const terminal = terminalExchanges(cascade, { signal: signal, outboundByMod: source.outboundByMod, stimulated: stimulated });
        const run = {
            signal: signal, model: source.model, stimulated: stimulated, seedModules: seedModules,
            cascade: cascade, terminal: terminal, time: request.time,
            /** @type {any} */ timing: null
        };
        run.timing = cascadeTiming(run);

        pulseRoot(run);
        if (run.timing.hasInboundStage && stimulated) emitInboundWave(run);
        cascade.hops.forEach(function (hop, hIdx) { emitHop(run, hop, hIdx); });
        emitTerminals(run);

        return signalResult(signal, {
            mode: 'stimulated',
            activeFlowId: request.activeFlowId,
            stimulatedModuleId: request.stimulatedId,
            cycleProgress: run.timing.phase
        });
    }

    O.physiology.evaluateStimulation = evaluateStimulation;
})(window['MVOrganism']);
