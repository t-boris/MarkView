// Code Organism: what flows across a channel, and the live packets of a selected one (DEC-018).
(function (O) {
    'use strict';

    const { protocolStyle } = O;

    const IMPORT_SNIPPET_PATTERNS = [
        /^(?:@testable\s+|@_exported\s+)?import\s+/,
        /^import\s*\(/,
        /^from\s+\S+\s+import\s+/,
        /^#\s*(?:include|import)\b/,
        /^(?:pub\s+)?(?:use|mod)\s+/,
        /^require(?:_relative)?[\s(]/,
        /^export\s+.+\s+from\s+/,
        /^(?:[A-Za-z_.]\w*\s+)?"[^"]+"$/
    ];

    /** Element kinds whose name differs from the protocol that carries them. */
    const ELEMENT_KIND_BY_PROTOCOL = { httpRpc: 'http', storage: 'sql', ipcQueue: 'ipc', messageBus: 'event' };

    /**
     * Detect whether a source evidence snippet is purely a compile-time import/include declaration.
     * @param {string|null|undefined} raw
     * @returns {boolean}
     */
    function isPureImportSnippet(raw) {
        const s = String(raw || '').trim();
        if (!s) return false;
        return IMPORT_SNIPPET_PATTERNS.some(function (pattern) { return pattern.test(s); });
    }

    /**
     * @param {boolean} isImport
     * @param {RegExpMatchArray|null} callMatch
     * @param {string} primary
     */
    function elementKind(isImport, callMatch, primary) {
        if (isImport) return 'import';
        if (primary !== 'inProcess') return ELEMENT_KIND_BY_PROTOCOL[primary] || primary;
        return callMatch ? 'call' : 'typeRef';
    }

    /**
     * @param {string} snip
     * @param {boolean} isImport
     * @param {RegExpMatchArray|null} callMatch
     * @param {any} ev
     * @returns {string}
     */
    function elementName(snip, isImport, callMatch, ev) {
        const targetFile = String(ev.targetFilePath || '').split('/').pop();
        if (isImport) return snip.length <= 44 ? snip : ('import ' + targetFile);
        if (callMatch) return callMatch[1] + '()';
        return (snip.match(/\b([A-Z][A-Za-z0-9_]{2,})\b/) || [])[1] || targetFile || 'ref';
    }

    /**
     * @param {any} ev
     * @param {string} primary
     */
    function evidenceElement(ev, primary) {
        const snip = String(ev.snippet || '').trim();
        const isImport = isPureImportSnippet(snip);
        const callMatch = !isImport ? snip.match(/\b([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*){0,2})\s*\(/) : null;
        return {
            name: elementName(snip, isImport, callMatch, ev),
            kind: elementKind(isImport, callMatch, primary),
            sourceFilePath: ev.sourceFilePath || '',
            targetFilePath: ev.targetFilePath || '',
            line: Number(ev.line) || 1,
            snippet: snip
        };
    }

    /**
     * The elements the analyzer reported for a channel, or else those read from the vessel's evidence.
     * @param {any} vessel
     * @param {any} ch
     * @param {string} primary
     * @returns {Array<{ name: string, kind: string, sourceFilePath: string, targetFilePath: string, line: number, snippet: string }>}
     */
    function channelElements(vessel, ch, primary) {
        if (ch && Array.isArray(ch.flowingElements) && ch.flowingElements.length) return ch.flowingElements.slice();
        /** @type {Array<{ name: string, kind: string, sourceFilePath: string, targetFilePath: string, line: number, snippet: string }>} */
        const elements = [];
        if (!vessel || !Array.isArray(vessel.evidence)) return elements;
        /** @type {Set<string>} */ const seen = new Set();
        vessel.evidence.slice(0, 14).forEach(function (ev) {
            const element = evidenceElement(ev, primary);
            const key = element.kind + '|' + element.name + '|' + element.sourceFilePath;
            if (seen.has(key)) return;
            seen.add(key);
            elements.push(element);
        });
        return elements;
    }

    /**
     * @param {any} ch
     * @param {string} primary
     * @param {Array<{ kind: string }>} elements
     * @returns {'staticImport'|'runtimeCall'|'runtimeProtocol'}
     */
    function resolveChannelKind(ch, primary, elements) {
        if (ch && (ch.channelKind === 'staticImport' || ch.channelKind === 'runtimeCall' || ch.channelKind === 'runtimeProtocol')) {
            return ch.channelKind;
        }
        if (primary !== 'inProcess') return 'runtimeProtocol';
        const calls = elements.some(function (el) { return el.kind !== 'import' && el.kind !== 'typeRef'; });
        return calls ? 'runtimeCall' : 'staticImport';
    }

    /**
     * @param {'staticImport'|'runtimeCall'|'runtimeProtocol'} channelKind
     * @param {{ label: string }} style
     */
    function channelKindLabel(channelKind, style) {
        if (channelKind === 'staticImport') return 'Static Import · Compile-Time Dependency';
        if (channelKind === 'runtimeCall') return 'Runtime Channel · In-Process Calls';
        return 'Runtime Channel · ' + style.label;
    }

    /**
     * Classify a module vessel into Static Import vs Runtime Call vs Runtime Protocol Channel (DEC-018)
     * and return concrete elements (calls, routes, RPCs, queries, bridge ops, types, or imports) flowing across it.
     * @param {any} vessel
     * @param {any} ch
     * @param {boolean=} isDark
     */
    function classifyChannelInfo(vessel, ch, isDark) {
        const dark = isDark !== false;
        const primary = (ch && ch.primaryProtocol) || 'inProcess';
        const elements = channelElements(vessel, ch, primary);
        const channelKind = resolveChannelKind(ch, primary, elements);
        const isStaticImport = channelKind === 'staticImport';
        const styleKey = isStaticImport ? 'staticImport' : primary;
        const style = protocolStyle(styleKey, dark);

        return {
            channelKind: channelKind,
            isStaticImport: isStaticImport,
            isRuntime: !isStaticImport,
            protocol: primary,
            styleKey: styleKey,
            style: style,
            badgeLabel: isStaticImport ? 'Static Import' : style.label,
            kindLabel: channelKindLabel(channelKind, style),
            isBidirectional: Boolean(ch && ch.isBidirectional),
            elements: elements
        };
    }

    /** @param {any} vessel */
    function staticImportSpotlight(vessel) {
        const lineCount = Number(vessel.distinctLineCount) || ((vessel.evidence || []).length) || 1;
        return {
            isStaticImport: true,
            packets: [],
            midpointLabel: '╌ Static Import · ' + lineCount + (lineCount === 1 ? ' ref' : ' refs') + ' (compile-time)'
        };
    }

    /** What a packet says it carries: the element, else the channel's payload, else the protocol. */
    function carriedName(spot, el) {
        if (el) return el.name;
        return (spot.ch && spot.ch.payloadLabel) || spot.info.style.label;
    }

    /**
     * The `i`th packet of the spotlight described by `spot`.
     * @param {{ vessel: any, ch: any, info: any, elements: any[], count: number, cycleDur: number, time: number }} spot
     * @param {number} i
     */
    function channelPacket(spot, i) {
        const vessel = spot.vessel;
        const info = spot.info;
        const raw = ((spot.time / spot.cycleDur) + (i / spot.count)) % 1;
        const el = spot.elements.length ? spot.elements[i % spot.elements.length] : null;
        const reverse = info.isBidirectional && (i % 2 === 1);
        const name = carriedName(spot, el);
        return {
            id: 'selchan:' + vessel.id + ':' + i,
            flowId: 'selectedChannel',
            isBoundary: false,
            isChannelSpotlight: true,
            boundaryDirection: null,
            exchangeId: null,
            fromModuleId: reverse ? vessel.targetModuleId : vessel.sourceModuleId,
            toModuleId: reverse ? vessel.sourceModuleId : vessel.targetModuleId,
            fromFileId: null,
            toFileId: null,
            vesselId: vessel.id,
            reverse: reverse,
            transport: info.protocol,
            elementName: name,
            elementKind: el ? el.kind : info.protocol,
            progress: raw < 0 ? raw + 1 : raw,
            label: (reverse ? '← ' : '→ ') + name,
            shape: info.style.shape,
            color: info.style.colorDark,
            colorLight: info.style.colorLight,
            intensity: 1.38
        };
    }

    /**
     * @param {{ symbol: string, label: string }} style
     * @param {Array<{ name: string }>} elements
     */
    function spotlightSummary(style, elements) {
        const head = style.symbol + ' ' + style.label;
        if (!elements.length) return head;
        return head + ' · ' + elements[0].name + (elements.length > 1 ? ' (+' + (elements.length - 1) + ')' : '');
    }

    /**
     * Build live animated packets + traveling element labels specifically for a user-selected channel (DEC-018).
     * Static import edges intentionally emit zero runtime packets so the difference from active channels is unmistakable.
     * @param {any} vessel
     * @param {any} ch
     * @param {number} elapsedSec
     * @param {boolean=} isDark
     */
    function buildSelectedChannelPackets(vessel, ch, elapsedSec, isDark) {
        if (!vessel) return { isStaticImport: true, packets: [], midpointLabel: '' };
        const info = classifyChannelInfo(vessel, ch, isDark);
        if (info.isStaticImport) return staticImportSpotlight(vessel);

        const runtimeEls = info.elements.filter(function (el) {
            return el.kind !== 'import' && el.kind !== 'typeRef';
        });
        const displayEls = runtimeEls.length ? runtimeEls : info.elements;
        const speed = Math.max(0.65, Number(info.style.speed) || 1.2);
        const spot = {
            vessel: vessel,
            ch: ch,
            info: info,
            elements: displayEls,
            count: Math.max(3, Math.min(5, displayEls.length || 3)),
            cycleDur: Math.max(1.8, 3.2 / speed),
            time: Number(elapsedSec) || 0
        };
        /** @type {any[]} */ const packets = [];
        for (let i = 0; i < spot.count; i++) packets.push(channelPacket(spot, i));

        return {
            isStaticImport: false,
            packets: packets,
            midpointLabel: spotlightSummary(info.style, displayEls)
        };
    }

    Object.assign(O, {
        isPureImportSnippet: isPureImportSnippet,
        classifyChannelInfo: classifyChannelInfo,
        buildSelectedChannelPackets: buildSelectedChannelPackets
    });
})(window['MVOrganism']);
