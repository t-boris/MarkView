// Occurrences from one snapshot. The graph records only supported links.
// Lane and display order are for navigation, not evidence of execution order.
(function (O) {
    'use strict';

    const sourceOrigin = 'Source code · possible';
    const observedOrigin = 'Recording · observed';
    const key = loc => loc?.filePath + ':' + loc?.line;
    const fnName = fn => fn.qualifiedName || fn.name;
    const value = (origin, fields) => ({ origin, ...fields });
    const sourceValue = fields => value(sourceOrigin, fields);

    function graph(mode, label, model) {
        return {
            mode, label, snapshot: model.snapshotId,
            revision: revisionLabel(model),
            rows: [], byId: new Map(), children: new Map(), lanes: new Map([['main', 'Main path']])
        };
    }

    function revisionLabel(model) {
        if (model.sourceKind === 'liveWorkspace') {
            return 'Live local code' + (model.gitRevision ? ' · ' + model.gitRevision.slice(0, 8) : '');
        }
        return model.gitRevision ? model.gitRevision.slice(0, 12) + ' · ' + model.snapshotId : model.snapshotId;
    }

    function add(path, data, parents = [], context = {}) {
        const id = data.id || 'step-' + (path.rows.length + 1);
        const row = { id, parents, lane: context.lane || 'main', groups: context.groups || [],
            origin: path.mode === 'Recorded run' ? observedOrigin : sourceOrigin, ...data };
        path.rows.push(row);
        path.byId.set(id, row);
        linkChildren(path, id, parents);
        return row;
    }

    function linkChildren(path, id, parents) {
        for (const parent of parents) {
            if (!path.children.has(parent)) path.children.set(parent, []);
            path.children.get(parent).push(id);
        }
    }

    function entrySignature(entry) {
        if (!entry) return '';
        const boundary = entry.boundary;
        return JSON.stringify([entry.layer, entry.mechanism, entry.label,
            boundary?.direction, boundary?.operation, boundary?.destination,
            entry.points?.[0]?.source?.filePath, entry.site?.code?.callback, entry.listener?.subject]);
    }

    function awaitLabel(token, actions) {
        // An assigned result can carry the await in the right-hand expression.
        return actions.find(a => a.kind === 'Wait')?.label || (/^await\s/.test(token.expression) ? token.expression : '');
    }

    /** Shared by the source and recorded adapters. */
    O.scenarioKit = { sourceOrigin, observedOrigin, key, fnName, sourceValue };
    Object.assign(O, { scenarioGraph: graph, addOccurrence: add, entrySignature, awaitLabel });
})(window["MVOrganism"]);
