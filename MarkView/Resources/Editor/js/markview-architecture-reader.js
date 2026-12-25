// Project book. Read one chapter at a time, retaining source links and the original document map.
(function (A) {
    'use strict';
    if (!A.ready) return;
    const { el, ui, post } = A;
    const reader = document.createElement('div');
    reader.className = 'project-reader';
    reader.hidden = true;
    el.graph.parentElement.append(reader);

    function add(parent, tag, title = '', style = '') {
        const element = document.createElement(tag);
        element.textContent = title;
        element.className = style;
        parent.append(element);
        return element;
    }
    function button(parent, title, action, style = '') {
        const b = add(parent, 'button', title, style);
        b.onclick = action;
        return b;
    }
    function bookSwitch(reading) {
        return A.linkButton(reading ? 'Document map' : 'Read book', () => {
            ui.bookMap = reading;
            ui.graphKey = null;
            ui.overlay = 'none';
            /** @type {any} */ (window).showArchitecture(ui.payload);
        }, 'arch-btn');
    }
    function closeReader() {
        if (reader.hidden) return;
        ui.bookScroll = reader.querySelector('article')?.scrollTop || 0;
        reader.hidden = true;
        reader.replaceChildren();
        el.graph.parentElement.classList.remove('reading-book');
        el.legend.hidden = ui.view === 'process' || ui.view === 'organism' || ui.view === 'living';
        ui.graphKey = null;
    }
    function jump(view, node) {
        if (node && node.kind !== 'root') /** @type {any} */ (window).architectureFocus(node.id,view);
        else el.views.find(b => b.dataset.archView === view)?.click();
    }
    function viewOf(snap, id) { return snap.views.find(view => view.id === id); }
    function source(parent, node) {
        if (!node.path) return;
        button(parent, node.path + (node.line ? ':' + node.line : ''), () => post('openFile', A.entityTarget(node)), 'book-source');
    }
    function chart(parent, title, rows) {
        if (!rows.length) return;
        const figure = add(parent, 'figure');
        const peak = Math.max(1,...rows.map(r => r.value));
        for (const row of rows.slice(0,9)) {
            const line = add(figure,'div','','book-bar');
            add(line,'span',row.label);
            const bar = add(line,'i');
            bar.style.width = (row.value * 100 / peak) + '%';
            add(line,'b',row.value.toLocaleString());
        }
        add(figure,'figcaption',title);
    }
    function description(page, text) { if (text) add(page,'p',text); }

    function encodeFileURL(absPath) {
        const parts = String(absPath || '').split('/').map(p => encodeURIComponent(p));
        return 'file://' + (parts[0] === '' ? '' : '/') + parts.join('/');
    }

    function dirOfPath(relPath) {
        const parts = String(relPath || '').split('/');
        parts.pop();
        return parts.join('/');
    }

    function resolveRelativePath(baseRelFile, href) {
        if (!href || /^(?:https?:|mailto:|tel:|#|data:|markview-)/i.test(href)) return null;
        const cleanHref = href.split('#')[0].split('?')[0];
        if (!cleanHref) return null;
        let decoded = cleanHref;
        try { decoded = decodeURIComponent(cleanHref); } catch (e) {}
        const stack = dirOfPath(baseRelFile).split('/').filter(Boolean);
        for (const seg of decoded.split('/')) {
            if (!seg || seg === '.') continue;
            if (seg === '..') {
                if (!stack.length) return null;
                stack.pop();
            } else {
                stack.push(seg);
            }
        }
        return stack.join('/');
    }

    function stripDuplicateHeading(text, title) {
        const trimmed = String(text || '').trim();
        if (!trimmed || !title) return trimmed;
        const lines = trimmed.split('\n');
        const first = lines[0].trim();
        if (first.startsWith('# ')) {
            const heading = first.slice(2).trim();
            if (heading.toLowerCase() === String(title).trim().toLowerCase()) {
                return lines.slice(1).join('\n').trim();
            }
        }
        return trimmed;
    }

    function looksTruncated(node, text) {
        if (node && node.summaryTruncated) return true;
        const trimmed = String(text || '').trim();
        return trimmed.endsWith('…') || trimmed.endsWith('...');
    }

    /** Renders Markdown safely inside Project Book, resolving embedded source images and relative document links. */
    function renderMarkdown(page, rawText, node) {
        const cleaned = stripDuplicateHeading(rawText, node && node.name);
        if (!cleaned) return;
        const win = /** @type {any} */ (window);
        const renderer = (typeof md !== 'undefined' && md && typeof md.render === 'function')
            ? md
            : (win.markdownit ? win.markdownit({ html: false, linkify: true, breaks: false }) : null);
        if (!renderer || !win.mvKit || typeof win.mvKit.sanitizeHtml !== 'function') {
            description(page, cleaned);
            return;
        }
        const wrap = add(page, 'div', '', 'book-markdown');
        wrap.innerHTML = win.mvKit.sanitizeHtml(renderer.render(cleaned), 'markdown');
        // Remove any duplicate leading H1 if present after rendering.
        const firstEl = wrap.firstElementChild;
        if (firstEl && firstEl.tagName === 'H1' && node && node.name &&
            firstEl.textContent.trim().toLowerCase() === String(node.name).trim().toLowerCase()) {
            firstEl.remove();
        }
        const root = ui.payload && ui.payload.root;
        if (node && node.path && root && win.MarkViewDocumentFiles && typeof win.MarkViewDocumentFiles.resolvePictures === 'function') {
            const dir = dirOfPath(node.path);
            const absDir = root.replace(/\/+$/, '') + (dir ? '/' + dir : '') + '/';
            win.MarkViewDocumentFiles.resolvePictures(wrap, encodeFileURL(absDir));
        }
        if (node && node.path) {
            wrap.querySelectorAll('a[href]').forEach(link => {
                const rawHref = link.getAttribute('href') || '';
                const resolved = resolveRelativePath(node.path, rawHref);
                if (!resolved) return;
                link.addEventListener('click', evt => {
                    evt.preventDefault();
                    post('openFile', { path: resolved });
                });
            });
        }
        if (looksTruncated(node, cleaned)) {
            const notice = add(page, 'p', 'Excerpt truncated — open the full source document to read the rest.', 'book-truncated');
            notice.setAttribute('data-book-truncated', 'true');
        }
    }

    function opening(page, snap) {
        const code = viewOf(snap,'code'), docs = viewOf(snap,'docs');
        const root = docs?.nodes.find(n => n.kind === 'root');
        const name = snap.codeModel?.name || snap.systemName || viewOf(snap,'modules')?.nodes[0]?.name || root?.name || 'Project';
        add(page,'h1',name);
        description(page, snap.codeModel?.purpose || snap.systemPurpose || root?.summary);
        if (root?.summary && (snap.codeModel?.purpose || snap.systemPurpose)) description(page,root.summary);
        const files = (code?.nodes || []).filter(n => n.kind === 'file'), languages = new Map();
        for (const f of files) languages.set(f.language || 'Other',(languages.get(f.language) || 0)+1);
        const chapters = (docs?.nodes || []).filter(n => n.kind === 'doc');
        description(page, 'This edition covers ' + files.length.toLocaleString() + ' source files and ' +
            chapters.length.toLocaleString() + ' project documents.');
        chart(page,'Source files by language', [...languages].map(([label,value]) => ({label,value})).sort((a,b)=>b.value-a.value));
        const intro = chapters.find(n => /^(readme|overview)(\.|$)/i.test(n.name) && n.summary);
        if (intro) { renderMarkdown(page, intro.summary, intro); source(page, intro); }
    }
    function branches(page, view, key) {
        const idx = A.indexView(view);
        const children = id => (idx.children.get(id) || []).map(k => idx.byId.get(k));
        const roots = view.nodes.filter(n => n.kind === 'root').flatMap(n => children(n.id));
        const sections = roots.filter(n => n.kind !== 'externalGroup');
        const bars = sections.map(n => ({ label:n.name, value:n.files || children(n.id).length })).filter(r=>r.value);
        if (bars.length) chart(page, key === 'code' ? 'Source files by technical layer' : 'Immediate sections by topic', bars.sort((a,b)=>b.value-a.value));
        const append = (box, node, depth) => {
            if (node.kind === 'file' || node.kind === 'entity') { source(box,node); return; }
            const kids = children(node.id);
            const part = add(box,'details');
            const heading = add(part,'summary',node.name);
            if (node.tech) add(heading,'small',node.tech);
            part.ontoggle = () => {
                if (!part.open || part.childElementCount > 1) return;
                const text = node.summary || node.purpose;
                if (text) {
                    if (node.path || /(?:^|\n)#{1,6}\s|\[[^\]]+\]\([^)]+\)|!\[[^\]]*\]\([^)]+\)/.test(text)) {
                        renderMarkdown(part, text, node);
                    } else {
                        description(part, text);
                    }
                }
                const actions = add(part, 'div', '', 'book-actions');
                if (node.path) source(actions, node);
                button(actions, 'Explore in ' + (key === 'logical' ? 'Logical' : key === 'code' ? 'Code' : 'Deployment'),
                    () => jump(key,{ id: node.reference || node.id }), 'book-source');
                for (const child of kids) append(part,child,depth+1);
            };
            if (depth === 0 && sections.length <= 8 || depth === 1 && node.summary && kids.length <= 4) part.open = true;
        };
        for (const node of sections) append(page,node,0);
    }
    function flow(page, graph) {
        add(page,'h2',graph.title);
        description(page,graph.question);
        const nodes = new Map(graph.nodes.map(n => [n.id,n]));
        const links = graph.edges.filter(e => nodes.has(e.from) && nodes.has(e.to));
        if (links.length) {
            const figure = add(page,'figure');
            for (const link of links.slice(0,12)) {
                const line = add(figure,'div','','book-flow');
                add(line,'b',nodes.get(link.from).title);
                add(line,'span',link.label + ' →');
                add(line,'b',nodes.get(link.to).title);
            }
            add(figure,'figcaption','Traced interactions');
        }
        for (const node of graph.nodes) {
            add(page,'h3',node.title);
            description(page,node.explanation);
            for (const site of node.sources || []) source(page,site);
        }
    }

    function organsFromOrganism(snap) {
        const state = ui.payload && ui.payload.organismState;
        const model = state && state.model;
        const groups = model && model.anatomy && model.anatomy.organGroups;
        if (!Array.isArray(groups) || !groups.length) return [];
        const isLive = state.sourceKind === 'liveWorkspace' || !state.sourceKind;
        const revMatches = state.gitRevision && snap && snap.gitHead &&
            (state.gitRevision === snap.gitHead || state.gitRevision.startsWith(snap.gitHead) || snap.gitHead.startsWith(state.gitRevision));
        if (!isLive && !revMatches) return [];
        const organsByModule = model.anatomy.organs || {};
        const filesById = new Map((model.files || []).map(f => [f.id, f]));
        return groups.map(g => {
            const members = (g.fileIds && g.fileIds.length) ? g.fileIds
                : ((g.evidence && g.evidence.fileIds && g.evidence.fileIds.length) ? g.evidence.fileIds : (g.moduleIds || []));
            let role = g.runtimeRole || '';
            if (!role) {
                const counts = new Map();
                const modIds = (g.moduleIds && g.moduleIds.length)
                    ? g.moduleIds
                    : [...new Set(members.map(fid => filesById.get(fid)?.moduleId).filter(Boolean))];
                for (const mid of modIds) {
                    const sys = organsByModule[mid]?.system;
                    if (sys) counts.set(sys, (counts.get(sys) || 0) + 1);
                }
                let best = '', max = 0;
                for (const [k, v] of counts) if (v > max) { max = v; best = k; }
                role = best;
            }
            return {
                id: g.id,
                name: g.name,
                purpose: (g.evidence && g.evidence.responsibility) || (members.length + ' members · ' + (g.loc || 0) + ' lines'),
                members: members,
                system: g.runtimeSystem || (g.id === 'organ:unassigned' ? 'Unresolved code' : null),
                role: role || null,
                loc: g.loc || 0
            };
        }).filter(o => o.members.length > 0);
    }

    function currentModelOrgans(snap) {
        const fromPayload = Array.isArray(ui.payload.bookOrgans) ? ui.payload.bookOrgans : [];
        if (fromPayload.length) return fromPayload;
        return organsFromOrganism(snap);
    }

    function anatomy(page, organs) {
        if (!organs.length) {
            const box = add(page, 'div', '', 'book-absence');
            add(box, 'p', 'No architecture organ model is currently built for this X-Ray snapshot. Open Organism to build the 3D anatomy model from source semantics, or run Analyze to map capabilities and organs.');
            const actions = add(box, 'div', '', 'book-actions');
            button(actions, 'Open Living view', () => jump('living', null), 'book-source');
            button(actions, 'Run Analyze', () => post('analyze'), 'book-source');
            return;
        }
        const bars = organs.map(o => ({ label: o.name, value: (o.members || []).length })).filter(r => r.value);
        if (bars.length) chart(page, 'Organ membership (files / modules)', bars.sort((a, b) => b.value - a.value));
        const systems = new Map();
        for (const organ of organs) {
            const key = organ.system || 'Independent organs';
            if (!systems.has(key)) systems.set(key, []);
            systems.get(key).push(organ);
        }
        const kit = window['MVOrganismScene'] && window['MVOrganismScene'].kit;
        const orgApi = window['MVOrganism'];
        for (const [name, parts] of systems) {
            add(page,'h2',name);
            for (const part of parts) {
                const figure = add(page,'figure','','book-organ');
                if (kit && typeof kit.illustrateShell === 'function' && typeof kit.shellDesign === 'function' && orgApi) {
                    const canvas = add(figure,'canvas');
                    canvas.width = canvas.height = 256;
                    const ctx = canvas.getContext('2d');
                    if (ctx) {
                        ctx.translate(128,128);
                        ctx.shadowBlur = 9;
                        ctx.shadowColor = '#42d9ea';
                        kit.illustrateShell(ctx,kit.shellDesign(part.role, (part.members || []).length),112,
                            orgApi.systemPalette(part.role,true),false);
                    }
                }
                const body = add(figure,'div');
                add(body,'h3',part.name);
                const count = (part.members || []).length;
                if (part.role || count) {
                    const meta = [part.role, count ? (count + (count === 1 ? ' member' : ' members')) : ''].filter(Boolean).join(' · ');
                    add(body, 'small', meta);
                }
                description(body,part.purpose);
            }
        }
        button(page,'Explore Living view',()=>jump('living',null),'book-source');
    }
    function documents(page, docs) {
        const idx = A.indexView(docs);
        const chapters = docs.nodes.filter(n => n.kind === 'doc');
        const search = add(page,'input');
        search.type = 'search';
        search.placeholder = 'Find a document';
        const list = add(page,'div');
        function render() {
            list.replaceChildren();
            const q = search.value.toLowerCase();
            for (const doc of chapters.filter(d => [d.name,d.summary,d.path].join(' ').toLowerCase().includes(q))) {
                const item = add(list,'details');
                add(item,'summary',doc.name);
                item.ontoggle = () => {
                    if (!item.open || item.childElementCount > 1) return;
                    renderMarkdown(item, doc.summary, doc);
                    source(item, doc);
                    function sections(id) {
                        for (const child of idx.children.get(id) || []) {
                            const section = idx.byId.get(child);
                            if (section.kind !== 'section') continue;
                            add(item, 'h3', section.name);
                            renderMarkdown(item, section.summary, section);
                            source(item, section);
                            sections(child);
                        }
                    }
                    sections(doc.id);
                };
            }
        }
        search.oninput = render;
        render();
    }
    function openReader(snap) {
        const chapters = [{ name:'Introduction', read: page => opening(page,snap) }];
        function include(id, name, key) {
            const view = viewOf(snap,id);
            if (view?.nodes.length > 1) chapters.push({name,read: page => branches(page,view,key)});
        }
        include('functional','What the project does','logical');
        include('code','Code and architecture','code');
        const processes = snap.processGraphs || [];
        if (processes.length) chapters.push({ name:'How it works', read: p => processes.forEach(s=>flow(p,s.graph)) });
        const organs = currentModelOrgans(snap);
        chapters.push({ name: 'Organs and systems', read: p => anatomy(p, organs) });
        include('deployment','Deployment and services','deployment');
        const docs = viewOf(snap,'docs');
        if (docs?.nodes.some(n=>n.kind==='doc')) chapters.push({name:'Project documents',read:p=>documents(p,docs)});
        reader.hidden = false;
        el.graph.parentElement.classList.add('reading-book');
        el.legend.hidden = true;
        el.crumbs.replaceChildren(bookSwitch(true));
        reader.replaceChildren();
        const toc = add(reader,'nav'), page = add(reader,'article');
        page.tabIndex = 0;
        add(toc,'strong','Contents');
        function show(i) {
            ui.bookPage = i;
            page.replaceChildren();
            const chapter = chapters[i];
            toc.querySelectorAll('button').forEach((b,j) => b.classList.toggle('current',i === j));
            add(page,'div','PROJECT BOOK     /     ' + String(i+1).padStart(2,'0'),'book-kicker');
            if (i) add(page,'h1',chapter.name);
            chapter.read(page);
            const footer = add(page,'footer');
            if (i) button(footer,'← ' + chapters[i-1].name,()=>show(i-1));
            if (i+1 < chapters.length) button(footer,chapters[i+1].name + ' →',()=>show(i+1));
            page.scrollTop = 0;
        }
        chapters.forEach((c,i)=>button(toc, String(i+1).padStart(2,'0') + '   ' + c.name,()=>show(i)));
        show(Math.min(ui.bookPage || 0,chapters.length-1));
        page.scrollTop = ui.bookScroll || 0;
    }
    Object.assign(A,{ closeReader, openReader, bookSwitch, readerVisible: () => !reader.hidden });
})(window['MVArchitecture']);
