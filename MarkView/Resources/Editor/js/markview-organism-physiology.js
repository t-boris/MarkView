// Code Organism: what one instant of the living physiology collects — excitation, packets and the step shown
// in the signal ticker. Used by the flow and stimulation evaluators.
(function (O) {
    'use strict';

    /** An empty instant. */
    function createSignal() {
        return {
            /** @type {Record<string, number>} */ organ: {},
            /** @type {Record<string, number>} */ vessel: {},
            /** @type {Record<string, number>} */ exchange: {},
            /** @type {Set<string>} */ moduleIds: new Set(),
            /** @type {Set<string>} */ vesselIds: new Set(),
            /** @type {any[]} */ packets: [],
            /** @type {string[]} */ cascaded: [],
            /** @type {any} */ step: null,
            stepScore: -1
        };
    }

    /**
     * Bump excitation monotonically to max.
     * @param {Record<string, number>} map
     * @param {string|null|undefined} id
     * @param {number} value
     */
    function bumpExcite(map, id, value) {
        if (!id) return;
        const clamped = Math.max(0, Math.min(1, value));
        if ((map[id] || 0) < clamped) map[id] = clamped;
    }

    /**
     * Pick the strongest currently active step for HUD signal ticker.
     * @param {{ step: any, stepScore: number }} signal
     * @param {any} stepObj
     * @param {number} score
     */
    function considerStep(signal, stepObj, score) {
        if (score > signal.stepScore) {
            signal.stepScore = score;
            signal.step = stepObj;
        }
    }

    /**
     * Resolve human-friendly module name when `model` is available.
     * @param {any} model
     * @param {string|null|undefined} id
     * @returns {string}
     */
    function moduleName(model, id) {
        if (!id) return '';
        const mods = (model && model.modules) || [];
        for (let i = 0; i < mods.length; i++) {
            if (mods[i].id === id) return mods[i].name || id;
        }
        return id;
    }

    /**
     * A packet drawn in protocol style `ps`; `fields` overrides the parts that are not the default.
     * @param {any} ps
     * @param {Record<string, any>} fields
     */
    function packet(ps, fields) {
        return Object.assign({
            id: '',
            flowId: '',
            isBoundary: false,
            boundaryDirection: null,
            exchangeId: null,
            fromModuleId: null,
            toModuleId: null,
            fromFileId: null,
            toFileId: null,
            vesselId: null,
            transport: ps.id,
            dataFormat: '',
            peerName: null,
            progress: 0,
            label: '',
            shape: ps.shape,
            color: ps.colorDark,
            colorLight: ps.colorLight,
            intensity: 1.0
        }, fields);
    }

    /** The name and format an external exchange is labelled with. */
    function exchangeLabel(ex, ps) {
        return ex.peerName + ' (' + (ex.dataFormat || ps.label) + ')';
    }

    /**
     * The packet fields every exchange crossing shares.
     * @param {any} ex
     * @param {any} ps
     * @param {'inbound'|'outbound'} direction
     */
    function exchangeFields(ex, ps, direction) {
        return {
            isBoundary: true,
            boundaryDirection: direction,
            exchangeId: ex.id,
            dataFormat: ex.dataFormat || '',
            peerName: ex.peerName || '',
            label: exchangeLabel(ex, ps)
        };
    }

    /**
     * The ticker step of an exchange crossing.
     * @param {any} ex
     * @param {any} ps
     * @param {{ index: number, direction: 'inbound'|'outbound', fromModuleId: string|null, toModuleId: string|null }} crossing
     */
    function boundaryStep(ex, ps, crossing) {
        return {
            index: crossing.index,
            isBoundary: true,
            boundaryDirection: crossing.direction,
            exchangeId: ex.id,
            fromModuleId: crossing.fromModuleId,
            toModuleId: crossing.toModuleId,
            transport: ps.id,
            dataFormat: ex.dataFormat || '',
            peerName: ex.peerName || ''
        };
    }

    /**
     * The evaluator's result.
     * @param {ReturnType<typeof createSignal>} signal
     * @param {{ mode: string, activeFlowId: string, stimulatedModuleId: string|null, cycleProgress: number }} head
     */
    function signalResult(signal, head) {
        return {
            mode: head.mode,
            activeFlowId: head.activeFlowId,
            stimulatedModuleId: head.stimulatedModuleId,
            cycleProgress: head.cycleProgress,
            activeOrganExcitation: signal.organ,
            activeVesselExcitation: signal.vessel,
            activeExchangeExcitation: signal.exchange,
            involvedModuleIds: signal.moduleIds,
            involvedVesselIds: signal.vesselIds,
            activePackets: signal.packets,
            activeStep: signal.step,
            cascadedModuleIds: signal.cascaded
        };
    }

    O.physiology = {
        createSignal: createSignal,
        bumpExcite: bumpExcite,
        considerStep: considerStep,
        moduleName: moduleName,
        packet: packet,
        exchangeLabel: exchangeLabel,
        exchangeFields: exchangeFields,
        boundaryStep: boundaryStep,
        signalResult: signalResult
    };
})(window['MVOrganism']);
