// Code Organism: the inside of one organ (modules, files, links and ports) and message-bus routes.
(function (O) {
    'use strict';

    const { anatomyChannelMap, resolveVesselChannel, classifyChannelInfo } = O;

    /**
     * Publications made by `target`, the function a handler calls.
     * @param {any[]} subjects
     * @param {any} call
     * @param {any} target
     */
    function publicationsBy(subjects, call, target) {
        const outputs = [];
        for (const topic of subjects) {
            for (const publication of topic.publishers) {
                if (publication.functionId !== target.id) continue;
                outputs.push({ topic, publication, forwarded: call.use === 'forwardMessage' &&
                    !!(publication.code && publication.code.sendsParameterData) });
            }
        }
        return outputs;
    }

    /** The subscription a delivery lands on, with what its handler calls; null when the analyzer has no such site. */
    function deliveryReceiver(match, subjects, idx) {
        const listener = subjects.find(s => s.id === (match.subscriptionId || match.subjectId));
        const site = listener && listener.subscribers.find(s => s.fileId === match.targetFileId && s.line === match.targetLine);
        if (!site) return null;
        const code = site.code || {};
        const handler = idx.functionsById.get(code.handlerId);
        const calls = (handler && code.calls || []).map(call => {
            const target = idx.functionsById.get(call.functionId);
            const outputs = target ? publicationsBy(subjects, call, target) : [];
            return { call, target, outputs };
        });
        return { site, listener, handler, calls };
    }

    // Follow only the analyzer's matches. Registration is not execution, and a publisher
    // in the same file as a handler is relevant only through a resolved call.
    function messageRoute(bus, subject, sender, idx) {
        const subjects = bus.subjects || [];
        const matches = (bus.deliveries || []).filter(d => d.subjectId === subject.id &&
            d.sourceFileId === sender.fileId && d.sourceLine === sender.line);
        const receivers = matches.map(match => deliveryReceiver(match, subjects, idx)).filter(Boolean);
        const id = JSON.stringify([bus.id, subject.id, sender.fileId, sender.line]);
        return { id, bus, subject, sender, origin: idx.functionsById.get(sender.functionId), receivers };
    }

    // The supplied example is optional. Never inject these inputs into source exploration.
    function supportsOrderExample(projection) {
        return !!projection && projection.type.split('.').pop() === 'Order' && projection.sentField === 'ID' &&
            projection.fields.some(f => f.name === 'ID' && f.type === 'string') &&
            projection.fields.some(f => f.name === 'Cents' && f.type === 'int64');
    }

    function orderExample(projection, id, cents) {
        if (!supportsOrderExample(projection)) return null;
        const bytes = new TextEncoder().encode(id);
        const preview = Array.from(bytes.slice(0, 32), b => '0x' + b.toString(16).padStart(2, '0')).join(' ');
        return {
            input: 'Order{ID: ' + JSON.stringify(id) + ', Cents: ' + cents + '}',
            wire: (preview || '[]') + (bytes.length > 32 ? ' …' : '') + ' · ' + bytes.length + (bytes.length === 1 ? ' byte' : ' bytes'),
            decoded: JSON.stringify(new TextDecoder().decode(bytes))
        };
    }

    function organOwners(groups) {
        const owner = new Map();
        for (const group of groups) {
            for (const id of group.moduleIds || []) owner.set(id, group);
            for (const id of group.fileIds || []) owner.set(id, group);
            for (const id of group.functionIds || []) owner.set(id, group);
        }
        return owner;
    }

    /** The only function of `file` whose lines enclose `line`, or null. */
    function enclosingFunctionId(idx, file, line) {
        if (!file || !line) return null;
        const matches = (idx.functionsByFile.get(file.id) || []).filter(fn =>
            fn.sourceLocation?.line <= line && line <= (fn.sourceLocation.endLine || fn.sourceLocation.line));
        return matches.length === 1 ? matches[0].id : null;
    }

    // Preserve physical source addresses. Only an explicit function identity or
    // a unique enclosing function can put a site in a different organ.
    function memberAt(idx) {
        const paths = new Map(Array.from(idx.filesById.values(), file => [file.filePath, file]));
        return site => {
            if (!site) return null;
            const id = site.code?.handlerId || site.functionId;
            if (idx.functionsById.has(id)) return id;
            const file = idx.filesById.get(site.fileId) || paths.get(site.filePath);
            return enclosingFunctionId(idx, file, site.line) || file?.moduleId || site.moduleId;
        };
    }

    /** What `organDetail` collects about one organ, and the tests of what belongs to it. */
    function organView(model, idx, group) {
        const anatomy = model.anatomy || {};
        const home = new Set(group.moduleIds || []);
        const fileHome = new Set(group.fileIds || []);
        const owner = organOwners(anatomy.organGroups || []);
        const local = id => {
            if (!id) return false;
            if (owner.has(id) && (idx.functionsById.has(id) || idx.filesById.has(id))) {
                return owner.get(id).id === group.id;
            }
            const fn = idx.functionsById.get(id);
            if (fn) {
                if (fileHome.size || owner.has(fn.fileId)) return owner.get(fn.fileId)?.id === group.id;
                return home.has(fn.moduleId);
            }
            const file = idx.filesById.get(id);
            if (file) return fileHome.has(file.id) || home.has(file.moduleId);
            return home.has(id);
        };
        return {
            model, idx, group, anatomy, home, fileHome, owner, local,
            at: memberAt(idx),
            peers: new Set(),
            links: [], ports: [], state: [], dependencies: [],
            vesselPairs: new Set()
        };
    }

    function organSources(idx, modules, functions, group) {
        const sources = new Map(modules.flatMap(mod => idx.filesByModule.get(mod.id) || []).map(f => [f.id, f]));
        for (const fid of group.fileIds || []) {
            if (idx.filesById.has(fid)) sources.set(fid, idx.filesById.get(fid));
        }
        for (const fn of functions) if (idx.filesById.has(fn.fileId)) sources.set(fn.fileId, idx.filesById.get(fn.fileId));
        return Array.from(sources.values());
    }

    function addLink(view, kind, item, from, to) {
        view.links.push({ kind, id: item.id, item, title: from + ' → ' + to });
    }

    /** `target` is what the port opens: its `kind` and `item`. `site` is the source place, when known. */
    function addPort(view, direction, title, target, site) {
        const { kind, item } = target;
        const id = JSON.stringify([kind, item.id, direction, site && site.fileId, site && site.line, site && site.role]);
        view.ports.push({ id, title, direction, site, target: { kind, id: item.id, item } });
    }

    function addFileLinks(view, fileIds) {
        const { idx } = view;
        (view.model.fileDependencies || []).forEach(dep => {
            if (fileIds.has(dep.sourceFileId) && fileIds.has(dep.targetFileId)) {
                addLink(view, 'fileDependency', dep, idx.filesById.get(dep.sourceFileId).name, idx.filesById.get(dep.targetFileId).name);
            }
        });
    }

    /** A vessel with one end inside the organ: an import is a dependency, anything else is a port. */
    function addCrossingVessel(view, vessel, ends, channels) {
        const { from, to, out } = ends;
        const other = out ? to : from;
        const peer = view.owner.get(other.id);
        if (peer) view.peers.add(peer);
        const ch = resolveVesselChannel(vessel, view.model, channels);
        const info = classifyChannelInfo(vessel, ch);
        const title = info.badgeLabel + ' · ' + (peer ? peer.name : other.modulePath);
        if (info.isStaticImport) {
            view.dependencies.push({ kind: 'vessel', id: vessel.id, item: vessel, title: from.modulePath + ' → ' + to.modulePath });
        } else {
            view.vesselPairs.add(JSON.stringify([vessel.sourceModuleId, vessel.targetModuleId]));
            const direction = ch && ch.isBidirectional ? 'bidirectional' : (out ? 'outbound' : 'inbound');
            addPort(view, direction, title, { kind: 'vessel', item: vessel });
        }
    }

    function addVesselRelation(view, vessel, channels) {
        const out = view.home.has(vessel.sourceModuleId), incoming = view.home.has(vessel.targetModuleId);
        if (!out && !incoming) return;
        const from = view.idx.modulesById.get(vessel.sourceModuleId), to = view.idx.modulesById.get(vessel.targetModuleId);
        if (!from || !to) return;
        if (out && incoming) {
            addLink(view, 'vessel', vessel, from.modulePath, to.modulePath);
            return;
        }
        addCrossingVessel(view, vessel, { from, to, out }, channels);
    }

    /** A call between two files that no organ claims is already shown by their vessel's port. */
    function shownByVessel(view, source, target) {
        const { owner } = view;
        return !owner.has(source.id) && !owner.has(target.id) &&
            view.vesselPairs.has(JSON.stringify([source.moduleId, target.moduleId]));
    }

    function addCallPort(view, source, call) {
        const { idx, owner, local } = view;
        const target = idx.functionsById.get(call.functionId);
        if (!target || local(source.id) === local(target.id)) return;
        const out = local(source.id);
        const other = out ? target : source;
        const peer = owner.get(other.id) || owner.get(other.moduleId);
        if (peer) view.peers.add(peer);
        if (shownByVessel(view, source, target)) return;
        addPort(view, out ? 'outbound' : 'inbound', source.name + ' → ' + target.name + (peer ? ' · ' + peer.name : ''),
            { kind: 'function', item: target }, call.source);
    }

    function addExchangePort(view, ex) {
        if (!(ex.connectedModuleIds || []).some(id => view.home.has(id))) return;
        if (ex.peerKind === 'database' || ex.peerKind === 'filesystem') view.state.push(ex);
        addPort(view, ex.direction, ex.peerName, { kind: 'externalExchange', item: ex });
    }

    // A matched subject can establish a possible neighbor without an import or a recorded delivery.
    function addRoutePeer(view, route) {
        const { local, owner } = view;
        const from = route.sourceFunctionId || route.sourceModuleId;
        const to = route.targetFunctionId || route.targetModuleId;
        const out = local(from);
        if (out === local(to)) return;
        const peer = owner.get(out ? to : from) || owner.get(out ? route.targetModuleId : route.sourceModuleId);
        if (peer) view.peers.add(peer);
    }

    function siteDirection(role) {
        if (role === 'request') return 'bidirectional';
        return role === 'subscribe' ? 'inbound' : 'outbound';
    }

    function addSubjectPorts(view, bus, subject) {
        const target = Object.assign({ busId: bus.id, busName: bus.displayName }, subject);
        (subject.publishers || []).concat(subject.subscribers || []).forEach(site => {
            if (!view.local(view.at(site))) return;
            addPort(view, siteDirection(site.role), site.role + ' · ' + subject.subject, { kind: 'messageSubject', item: target }, site);
        });
    }

    function addBusRelations(view, bus) {
        (bus.deliveries || []).forEach(route => addRoutePeer(view, route));
        (bus.subjects || []).forEach(subject => addSubjectPorts(view, bus, subject));
    }

    /**
     * Project the selected snapshot into both the inspector and the cutaway. Only member
     * modules contribute cells. A crossing references the peer without adopting its files.
     * @param {any} model @param {any} idx @param {any} group
     */
    function organDetail(model, idx, group) {
        const view = organView(model, idx, group);
        const modules = (group.moduleIds || []).map(id => idx.modulesById.get(id)).filter(Boolean);
        const functions = Array.from(idx.functionsById.values()).filter(fn => view.local(fn.id));
        const files = organSources(idx, modules, functions, group);
        const fileIds = new Set(files.map(file => file.id));
        const manifests = new Set((group.evidence && group.evidence.manifestPaths) || []);
        const entries = Array.from(idx.entryPointsById.values()).filter(ep => view.local(view.at(ep)));
        const channels = anatomyChannelMap(model);

        entries.forEach(ep => addPort(view, 'inbound', ep.name, { kind: 'entryPoint', item: ep }, ep));
        addFileLinks(view, fileIds);
        (model.moduleVessels || []).forEach(v => addVesselRelation(view, v, channels));
        // A resolved call may have only an import in the aggregate vessel scanner.
        for (const source of idx.functionsById.values()) {
            for (const call of source.directCalls || []) addCallPort(view, source, call);
        }
        (view.anatomy.externalExchanges || []).forEach(ex => addExchangePort(view, ex));
        (view.anatomy.messageBuses || []).forEach(bus => addBusRelations(view, bus));
        return {
            modules, files, functions,
            links: view.links, ports: view.ports, dependencies: view.dependencies, state: view.state,
            neighbors: Array.from(view.peers),
            manifests: files.filter(file => manifests.has(file.filePath)),
            entries
        };
    }

    Object.assign(O, {
        organOwners: organOwners,
        memberAt: memberAt,
        organDetail: organDetail,
        messageRoute, supportsOrderExample, orderExample
    });
})(window['MVOrganism']);
