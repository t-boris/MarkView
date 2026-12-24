// Code Organism: continuous living physiology — a selected vital flow, the baseline flows and the ambient
// traffic of external exchanges (DEC-013, DEC-014). Stimulation lives in markview-organism-stimulation.js.
(function (O) {
    'use strict';

    const { anatomyChannelMap, resolveVesselChannel, classifyChannelInfo, protocolStyle } = O;
    const {
        createSignal, bumpExcite, considerStep, moduleName, packet, exchangeLabel, exchangeFields, boundaryStep,
        signalResult, evaluateStimulation
    } = O.physiology;

    function addOutbound(outboundByMod, ex) {
        (ex.connectedModuleIds || []).forEach(function (mid) {
            let list = outboundByMod.get(mid);
            if (!list) { list = []; outboundByMod.set(mid, list); }
            list.push(ex);
        });
    }

    /** Exchanges by ID, and by module the ones that send something out. */
    function exchangeIndex(exchanges) {
        /** @type {Map<string, any>} */ const exchangeById = new Map();
        /** @type {Map<string, any[]>} */ const outboundByMod = new Map();
        exchanges.forEach(function (ex) {
            exchangeById.set(ex.id, ex);
            if (ex.direction === 'outbound' || ex.direction === 'bidirectional') addOutbound(outboundByMod, ex);
        });
        return { exchangeById: exchangeById, outboundByMod: outboundByMod };
    }

    function fallbackStep(source, vessel, index, count) {
        const { model, chMap } = source;
        const ch = resolveVesselChannel(vessel, model, chMap);
        const ev = vessel.evidence && vessel.evidence[0];
        const span = 1 / Math.max(1, count);
        return {
            index: index,
            fromModuleId: vessel.sourceModuleId,
            toModuleId: vessel.targetModuleId,
            fromFileId: null,
            toFileId: null,
            fromFunctionId: null,
            toFunctionId: null,
            vesselId: vessel.id,
            transport: (ch && ch.primaryProtocol) || 'inProcess',
            actionLabel: moduleName(model, vessel.sourceModuleId) + ' → ' + moduleName(model, vessel.targetModuleId),
            sourcePath: ev ? ev.sourceFilePath : null,
            line: ev ? ev.line : null,
            startPhase: index * span,
            endPhase: (index + 1) * span
        };
    }

    /** A gentle fallback physiological loop preferring runtime channels over static imports. */
    function fallbackFlow(source) {
        const { model, chMap } = source;
        const allV = model.moduleVessels || [];
        const runtimeV = allV.filter(function (v) {
            return classifyChannelInfo(v, resolveVesselChannel(v, model, chMap)).isRuntime;
        });
        const steps = (runtimeV.length ? runtimeV : allV).slice(0, 4).map(function (v, i, arr) {
            return fallbackStep(source, v, i, arr.length);
        });
        return {
            id: 'baseline:fallback',
            title: 'Baseline Circulation',
            entryModuleId: steps[0] ? steps[0].fromModuleId : null,
            involvedModuleIds: Array.from(new Set(steps.reduce(function (acc, s) {
                acc.push(s.fromModuleId, s.toModuleId);
                return acc;
            }, /** @type {string[]} */ ([])))),
            steps: steps,
            cycleDurationSec: 5.5,
            inboundExchangeId: null,
            outboundExchangeIds: []
        };
    }

    /**
     * The selected flow, or else the top three, or else a loop made up from the vessels.
     * @returns {Array<{ flow: any, phaseOffset: number, intensity: number }>}
     */
    function flowsToRun(source, matchedFlow, allFlows) {
        if (matchedFlow) return [{ flow: matchedFlow, phaseOffset: 0, intensity: 1.0 }];
        if (allFlows.length > 0) {
            const topFlows = allFlows.slice(0, 3);
            return topFlows.map(function (fl, i) {
                return { flow: fl, phaseOffset: i / Math.max(1, topFlows.length), intensity: 0.78 };
            });
        }
        const model = source.model;
        if (model && (model.moduleVessels || []).length > 0) {
            return [{ flow: fallbackFlow(source), phaseOffset: 0, intensity: 0.65 }];
        }
        return [];
    }

    function flowPhase(entry, time) {
        const dur = Math.max(1.5, Number(entry.flow.cycleDurationSec) || 5.0);
        const rawPhase = ((time / dur) + entry.phaseOffset) % 1;
        return rawPhase < 0 ? rawPhase + 1 : rawPhase;
    }

    /** The module an inbound exchange enters the flow at. */
    function inboundTarget(flow, inEx) {
        return flow.entryModuleId || (inEx.connectedModuleIds && inEx.connectedModuleIds[0]) || null;
    }

    /** Where the inbound crossing starts in the source; falls back to the flow's entry point. */
    function inboundSite(flow, inEx) {
        const evIn = inEx.evidence && inEx.evidence[0];
        return {
            sourcePath: (evIn && evIn.filePath) || flow.entryFilePath || null,
            line: (evIn && evIn.line) || flow.entryLine || null
        };
    }

    /** 1. Inbound external exchange (phase 0.0 .. 0.18). */
    function emitFlowInbound(run) {
        const { signal, flow, phase, intensity } = run;
        const inEx = flow.inboundExchangeId ? run.exchangeById.get(flow.inboundExchangeId) : null;
        if (!inEx || !(phase >= 0 && phase <= 0.18)) return;
        const targetMod = inboundTarget(flow, inEx);
        const bProg = Math.max(0, Math.min(1, phase / 0.18));
        const ps = protocolStyle(inEx.transport, true);
        signal.packets.push(packet(ps, Object.assign(exchangeFields(inEx, ps, 'inbound'), {
            id: flow.id + ':in:' + inEx.id,
            flowId: flow.id,
            toModuleId: targetMod,
            progress: bProg,
            intensity: intensity
        })));
        bumpExcite(signal.exchange, inEx.id, intensity * (1 - bProg * 0.35));
        bumpExcite(signal.organ, targetMod, intensity * (0.28 + 0.72 * bProg));
        const crossing = { index: -1, direction: /** @type {'inbound'} */ ('inbound'), fromModuleId: null, toModuleId: targetMod };
        considerStep(signal, Object.assign(boundaryStep(inEx, ps, crossing), {
            actionLabel: '↘ ' + exchangeLabel(inEx, ps) + ' → ' + moduleName(run.model, targetMod)
        }, inboundSite(flow, inEx), {
            flowId: flow.id,
            flowTitle: flow.title || ''
        }), intensity * (1.05 - Math.abs(bProg - 0.5) * 0.3));
    }

    /** The share of the cycle a step occupies; steps without phases split it evenly. */
    function stepWindow(step, sIdx, count) {
        const start = typeof step.startPhase === 'number' ? step.startPhase : (sIdx / Math.max(1, count));
        const end = typeof step.endPhase === 'number' ? Math.max(start + 0.05, step.endPhase) : ((sIdx + 1) / Math.max(1, count));
        return { start: start, end: end };
    }

    function stepPackets(run, step, moment) {
        const { flow, intensity } = run;
        const { sIdx, progress, window: phases } = moment;
        const ps = protocolStyle(step.transport, true);
        const route = {
            flowId: flow.id,
            fromModuleId: step.fromModuleId,
            toModuleId: step.toModuleId,
            fromFileId: step.fromFileId || null,
            toFileId: step.toFileId || null,
            vesselId: step.vesselId || null,
            label: step.actionLabel || (moduleName(run.model, step.fromModuleId) + ' → ' + moduleName(run.model, step.toModuleId))
        };
        run.signal.packets.push(packet(ps, Object.assign({ id: flow.id + ':step:' + sIdx + ':a', progress: progress, intensity: intensity }, route)));

        // Emit a trailing harmonic corpuscle/spark when step duration is substantial
        if ((phases.end - phases.start) >= 0.22 && progress >= 0.28) {
            run.signal.packets.push(packet(ps, Object.assign({
                id: flow.id + ':step:' + sIdx + ':b',
                progress: Math.max(0, progress - 0.26),
                intensity: intensity * 0.72
            }, route)));
        }
    }

    /** Departure glow at the source organ, arrival surge at the target organ. */
    function exciteStep(run, step, progress) {
        const { signal, intensity } = run;
        if (progress < 0.4) {
            bumpExcite(signal.organ, step.fromModuleId, intensity * (1 - progress * 1.4));
        }
        if (progress > 0.55) {
            bumpExcite(signal.organ, step.toModuleId, intensity * ((progress - 0.55) / 0.45));
        }
        if (step.vesselId) bumpExcite(signal.vessel, step.vesselId, intensity);
    }

    function involveStep(signal, step) {
        if (step.vesselId) signal.vesselIds.add(step.vesselId);
        if (step.fromModuleId) signal.moduleIds.add(step.fromModuleId);
        if (step.toModuleId) signal.moduleIds.add(step.toModuleId);
    }

    function emitFlowStep(run, step, sIdx, count) {
        const { flow, phase, intensity } = run;
        involveStep(run.signal, step);

        const phases = stepWindow(step, sIdx, count);
        if (phase < phases.start || phase > phases.end) return;
        const progress = Math.max(0, Math.min(1, (phase - phases.start) / Math.max(0.02, phases.end - phases.start)));

        stepPackets(run, step, { sIdx: sIdx, progress: progress, window: phases });
        exciteStep(run, step, progress);
        considerStep(run.signal, Object.assign({}, step, {
            isBoundary: false,
            boundaryDirection: null,
            flowId: flow.id,
            flowTitle: flow.title || ''
        }), intensity * (1.0 - Math.abs(progress - 0.5) * 0.4));
    }

    /** 2. Internal physiological steps. */
    function emitFlowSteps(run) {
        const { signal, flow, phase, intensity } = run;
        const steps = flow.steps || [];
        if (!steps.length && flow.entryModuleId) {
            bumpExcite(signal.organ, flow.entryModuleId, intensity * (0.45 + 0.4 * Math.sin(phase * Math.PI * 2)));
        }
        steps.forEach(function (step, sIdx) { emitFlowStep(run, step, sIdx, steps.length); });
    }

    /** The module an outbound exchange leaves from: the last step's target, else one the flow involves. */
    function outboundSource(outEx, flow, lastStep) {
        const connected = outEx.connectedModuleIds || [];
        const lastTarget = lastStep && lastStep.toModuleId;
        const flowModSet = new Set(flow.involvedModuleIds || []);
        const preferred = lastStep && connected.indexOf(lastTarget) >= 0
            ? lastTarget
            : connected.find(function (id) { return flowModSet.has(id); });
        return preferred || connected[0] || lastTarget || flow.entryModuleId || null;
    }

    function emitFlowExit(run, outEx, exit) {
        const { signal, flow, intensity } = run;
        const { srcMod, progress, index } = exit;
        const ps = protocolStyle(outEx.transport, true);
        signal.packets.push(packet(ps, Object.assign(exchangeFields(outEx, ps, 'outbound'), {
            id: flow.id + ':out:' + outEx.id + ':' + index,
            flowId: flow.id,
            fromModuleId: srcMod,
            progress: progress,
            intensity: intensity
        })));
        bumpExcite(signal.organ, srcMod, intensity * (1 - progress * 0.45));
        bumpExcite(signal.exchange, outEx.id, intensity * (0.28 + 0.72 * progress));
        const evOut = outEx.evidence && outEx.evidence[0];
        const crossing = { index: (flow.steps || []).length + index, direction: /** @type {'outbound'} */ ('outbound'), fromModuleId: srcMod, toModuleId: null };
        considerStep(signal, Object.assign(boundaryStep(outEx, ps, crossing), {
            actionLabel: '↗ ' + moduleName(run.model, srcMod) + ' → ' + exchangeLabel(outEx, ps),
            sourcePath: (evOut && evOut.filePath) || null,
            line: (evOut && evOut.line) || null,
            flowId: flow.id,
            flowTitle: flow.title || ''
        }), intensity * (1.02 - Math.abs(progress - 0.5) * 0.3));
    }

    /** 3. Outbound external exchanges (phase 0.82 .. 1.0). */
    function emitFlowOutbound(run) {
        const { flow, phase } = run;
        const outIds = flow.outboundExchangeIds || [];
        if (!outIds.length || !(phase >= 0.82 && phase <= 1.0)) return;
        const progress = Math.max(0, Math.min(1, (phase - 0.82) / 0.18));
        const steps = flow.steps || [];
        const lastStep = steps.length ? steps[steps.length - 1] : null;
        outIds.forEach(function (exId, oIdx) {
            const outEx = run.exchangeById.get(exId);
            if (!outEx) return;
            const srcMod = outboundSource(outEx, flow, lastStep);
            if (!srcMod) return;
            emitFlowExit(run, outEx, { srcMod: srcMod, progress: progress, index: oIdx });
        });
    }

    /** Evaluate a single vital flow (including inbound & outbound boundary exchanges). */
    function playFlow(run) {
        const { signal, flow } = run;
        (flow.involvedModuleIds || []).forEach(function (mid) {
            signal.moduleIds.add(mid);
            if (run.isSelected) bumpExcite(signal.organ, mid, 0.22);
        });
        emitFlowInbound(run);
        emitFlowSteps(run);
        emitFlowOutbound(run);
    }

    function ambientDirection(ex, phase) {
        if (ex.direction === 'outbound') return 'outbound';
        return ex.direction === 'bidirectional' && phase >= 0.5 ? 'outbound' : 'inbound';
    }

    function emitAmbientExchange(signal, ex, exIdx, time) {
        const conn = ex.connectedModuleIds && ex.connectedModuleIds[0];
        if (!conn) return;
        const ps = protocolStyle(ex.transport, true);
        const ambDur = Math.max(2.2, 4.4 / ps.speed);
        const ambPhase = (((time / ambDur) + (exIdx * 0.27)) % 1 + 1) % 1;
        const dir = ambientDirection(ex, ambPhase);
        const segProg = ex.direction === 'bidirectional'
            ? (ambPhase >= 0.5 ? (ambPhase - 0.5) * 2 : ambPhase * 2)
            : ambPhase;
        signal.packets.push(packet(ps, Object.assign(exchangeFields(ex, ps, dir), {
            id: 'ambient:ex:' + ex.id,
            flowId: 'ambient',
            fromModuleId: dir === 'outbound' ? conn : null,
            toModuleId: dir === 'inbound' ? conn : null,
            progress: segProg,
            intensity: 0.58
        })));
        bumpExcite(signal.exchange, ex.id, 0.32 + 0.25 * Math.sin(ambPhase * Math.PI));
    }

    /** Gentle ambient packets across any external exchanges the flows did not cover. */
    function emitAmbient(signal, exchanges, time) {
        /** @type {Set<string>} */
        const covered = new Set();
        signal.packets.forEach(function (p) {
            if (p.isBoundary && p.exchangeId) covered.add(p.exchangeId);
        });
        exchanges.forEach(function (ex, exIdx) {
            if (covered.has(ex.id)) return;
            emitAmbientExchange(signal, ex, exIdx, time);
        });
    }

    /** A single selected vital flow, or the baseline top-3 physiology. */
    function evaluateFlows(source, request) {
        const { anatomy, exchanges } = source;
        const signal = createSignal();
        const allFlows = (anatomy && anatomy.vitalFlows) || [];
        const matchedFlow = request.activeFlowId !== 'all'
            ? allFlows.find(function (f) { return f.id === request.activeFlowId; }) || null
            : null;
        const entries = flowsToRun(source, matchedFlow, allFlows);

        let primaryCycleProgress = 0;
        entries.forEach(function (entry, flowIndex) {
            const phase = flowPhase(entry, request.time);
            if (flowIndex === 0) primaryCycleProgress = phase;
            playFlow({
                signal: signal, model: source.model, exchangeById: source.exchangeById,
                flow: entry.flow, intensity: entry.intensity, phase: phase, isSelected: Boolean(matchedFlow)
            });
        });

        // In baseline 'all' mode, also run ambient traffic
        if (!matchedFlow && exchanges.length > 0) emitAmbient(signal, exchanges, request.time);

        return signalResult(signal, {
            mode: matchedFlow ? 'singleFlow' : (entries.length ? 'baseline' : 'idle'),
            activeFlowId: request.activeFlowId,
            stimulatedModuleId: null,
            cycleProgress: primaryCycleProgress
        });
    }

    /**
     * Deterministic continuous living physiology & interactive stimulation evaluator (DEC-013, DEC-014).
     * Drives flowing protocol packets, membrane excitation, and inbound/outbound external exchanges
     * with zero side effects or randomness.
     * @param {any} anatomy
     * @param {string|null|undefined} activeFlowId
     * @param {string|null|undefined} stimulatedModuleId
     * @param {number} elapsedSec
     * @param {any=} model
     */
    function evaluateVitalFlow(anatomy, activeFlowId, stimulatedModuleId, elapsedSec, model) {
        const time = Number.isFinite(Number(elapsedSec)) ? Math.max(0, Number(elapsedSec)) : 0;
        const flowId = String(activeFlowId || 'all');
        const stimId = stimulatedModuleId ? String(stimulatedModuleId) : null;

        const exchanges = (anatomy && anatomy.externalExchanges) || [];
        const index = exchangeIndex(exchanges);
        const source = {
            anatomy: anatomy,
            model: model,
            chMap: anatomyChannelMap(model || { anatomy: anatomy }),
            exchanges: exchanges,
            exchangeById: index.exchangeById,
            outboundByMod: index.outboundByMod
        };

        if (stimId) return evaluateStimulation(source, { stimulatedId: stimId, activeFlowId: flowId, time: time });
        return evaluateFlows(source, { activeFlowId: flowId, time: time });
    }

    Object.assign(O, { evaluateVitalFlow: evaluateVitalFlow });
})(window['MVOrganism']);
