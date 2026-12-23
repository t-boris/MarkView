(function(P) {
    function points(section) {
        return [section.startPoint].concat(section.bendPoints || [], [section.endPoint]);
    }

    function path(line) {
        return line.map(function(point, i) {
            return (i ? 'L' : 'M') + Math.round(point.x * 10) / 10 + ' ' + Math.round(point.y * 10) / 10;
        }).join(' ');
    }

    function wrap(text, size) {
        const words = String(text || '').split(/\s+/).flatMap(function(word) {
            const pieces = [];
            for (let i = 0; i < word.length; i += size) pieces.push(word.slice(i, i + size));
            return pieces;
        }), lines = [];
        let line = '';
        words.forEach(function(word) {
            if (line && (line + ' ' + word).length > size) { lines.push(line); line = ''; }
            line += (line ? ' ' : '') + word;
        });
        if (line) lines.push(line);
        if (lines.length > 3) return lines.slice(0, 2).concat(lines[2].slice(0, size - 3) + '...');
        return lines.length ? lines : [''];
    }

    function forwardEdge(edge) {
        const show = edge.kind === 'branch' || edge.kind === 'error' || edge.kind === 'parallel';
        const lines = wrap(edge.label, 18);
        return { id: edge.id, sources: [edge.from], targets: [edge.to],
            labels: show ? [{ id: edge.id + '-label', text: edge.label,
                width: Math.min(124, Math.max.apply(null, lines.map(function(line) { return line.length; })) * 6.5 + 8),
                height: lines.length * 14 + 4 }] : [] };
    }

    function elkGraph(level, forward, down) {
        const ids = new Set(level.nodes.map(function(node) { return node.id; }));
        return {
            id: 'process',
            layoutOptions: {
                'elk.algorithm': 'layered', 'elk.direction': down ? 'DOWN' : 'RIGHT',
                'elk.edgeRouting': 'ORTHOGONAL', 'elk.padding': '[top=32,left=32,bottom=32,right=32]',
                'elk.spacing.nodeNode': '38', 'elk.layered.spacing.nodeNodeBetweenLayers': '58',
                'elk.layered.considerModelOrder.strategy': 'NODES_AND_EDGES',
                'elk.layered.crossingMinimization.strategy': 'LAYER_SWEEP',
                'elk.layered.nodePlacement.strategy': 'NETWORK_SIMPLEX',
                'elk.layered.mergeEdges': 'false'
            },
            children: level.nodes.map(function(node) { return { id: node.id, width: 156, height: 82 }; }),
            edges: forward.filter(function(edge) { return ids.has(edge.from) && ids.has(edge.to); }).map(forwardEdge)
        };
    }

    function placedNodes(placed, shift) {
        const positions = new Map();
        (placed.children || []).forEach(function(node) {
            if (![node.x, node.y, node.width, node.height].every(Number.isFinite)) throw new Error('Invalid process layout');
            positions.set(node.id, { x: node.x + shift.x, y: node.y + shift.y, width: node.width, height: node.height });
        });
        return positions;
    }

    function placedEdges(placed, grouped, shift) {
        function shifted(point) { return { x: point.x + shift.x, y: point.y + shift.y }; }
        const edges = [];
        (placed.edges || []).forEach(function(edge) {
            const original = grouped.find(function(item) { return item.id === edge.id; });
            if (!original || !edge.sections || !edge.sections.length) return;
            const sections = edge.sections.map(function(section) { return points(section).map(shifted); });
            const label = edge.labels && edge.labels[0];
            edges.push(Object.assign({}, original, { sections: sections,
                labelBox: label ? { x: label.x + shift.x, y: label.y + shift.y, width: label.width,
                    height: label.height, lines: wrap(original.label, 18) } : null }));
        });
        return edges;
    }

    // A return edge runs on a track of its own outside the drawing, alternating between the two sides.
    function returnEdge(edge, i, ends, frame) {
        const a = ends.from, b = ends.to;
        const first = i % 2 === 0, slot = Math.floor(i / 2), track = first
            ? frame.paddingBefore - 18 - slot * 34
            : frame.paddingBefore + frame.extent + 18 + slot * 34;
        const name = 'R' + (i + 1);
        let route, labelBox;
        if (frame.down) {
            const ax = a.x + a.width / 2, bx = b.x + b.width / 2;
            const sy = a.y + a.height, ty = b.y;
            route = [{ x: ax, y: sy }, { x: ax, y: sy + 16 }, { x: track, y: sy + 16 },
                { x: track, y: ty - 16 }, { x: bx, y: ty - 16 }, { x: bx, y: ty }];
            labelBox = { x: track - 12, y: (sy + ty) / 2 - 9, width: 24, height: 18, lines: [name] };
        } else {
            const ay = a.y + a.height / 2, by = b.y + b.height / 2;
            const sx = a.x + a.width, tx = b.x;
            route = [{ x: sx, y: ay }, { x: sx + 16, y: ay }, { x: sx + 16, y: track },
                { x: tx - 16, y: track }, { x: tx - 16, y: by }, { x: tx, y: by }];
            labelBox = { x: (sx + tx) / 2 - 12, y: track - 9, width: 24, height: 18, lines: [name] };
        }
        return Object.assign({}, edge, { sections: [route], labelBox: labelBox, returnName: name });
    }

    // Room for the return tracks on one side of the drawing.
    function trackPadding(count) { return count ? count * 34 + 20 : 0; }

    async function layout(level, elk, direction) {
        const down = direction === 'DOWN';
        const grouped = P.bundle(level.edges || []);
        const forward = grouped.filter(function(edge) { return edge.kind !== 'return'; });
        const returns = grouped.filter(function(edge) { return edge.kind === 'return'; });
        const placed = await elk.layout(elkGraph(level, forward, down));
        const paddingBefore = trackPadding(Math.ceil(returns.length / 2));
        const paddingAfter = trackPadding(Math.floor(returns.length / 2));
        const shift = { x: down ? paddingBefore : 0, y: down ? 0 : paddingBefore };
        const positions = placedNodes(placed, shift);
        const edges = placedEdges(placed, grouped, shift);
        const frame = { down: down, paddingBefore: paddingBefore, extent: down ? placed.width : placed.height };
        returns.forEach(function(edge, i) {
            const a = positions.get(edge.from), b = positions.get(edge.to);
            if (a && b) edges.push(returnEdge(edge, i, { from: a, to: b }, frame));
        });
        const tracks = paddingBefore + paddingAfter;
        return { nodes: positions, edges: edges, width: placed.width + (down ? tracks : 0),
            height: placed.height + (down ? 0 : tracks), direction: down ? 'DOWN' : 'RIGHT' };
    }

    Object.assign(P, { layout: layout, path: path });
})(window['MVProcess']);
