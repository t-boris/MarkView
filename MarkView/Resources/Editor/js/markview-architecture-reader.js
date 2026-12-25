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
        el.legend.hidden = ui.view === 'process' || ui.view === 'organism';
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
        if (intro) { description(page,intro.summary); source(page,intro); }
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
                description(part, node.summary || node.purpose);
                button(part, 'Explore in ' + (key === 'logical' ? 'Logical' : key === 'code' ? 'Code' : 'Deployment'),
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
    function anatomy(page, organs) {
        const systems = new Map();
        for (const organ of organs) {
            const key = organ.system || 'Independent organs';
            if (!systems.has(key)) systems.set(key,[]);
            systems.get(key).push(organ);
        }
        const kit = window['MVOrganismScene'].kit;
        for (const [name, parts] of systems) {
            add(page,'h2',name);
            for (const part of parts) {
                const figure = add(page,'figure','','book-organ'), canvas = add(figure,'canvas');
                canvas.width = canvas.height = 256;
                const ctx = canvas.getContext('2d');
                ctx.translate(128,128);
                ctx.shadowBlur = 9;
                ctx.shadowColor = '#42d9ea';
                kit.illustrateShell(ctx,kit.shellDesign(part.role,part.members.length),112,
                    window['MVOrganism'].systemPalette(part.role,true),false);
                const body = add(figure,'div');
                add(body,'h3',part.name);
                description(body,part.purpose);
            }
        }
        button(page,'Explore Organism',()=>jump('organism',null),'book-source');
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
                    description(item,doc.summary);
                    source(item,doc);
                    function sections(id) {
                        for (const child of idx.children.get(id) || []) {
                            const section = idx.byId.get(child);
                            if (section.kind !== 'section') continue;
                            add(item,'h3',section.name);
                            description(item,section.summary);
                            source(item,section);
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
        const organs = ui.payload.bookOrgans || [];
        if (organs.length) chapters.push({name:'Organs and systems', read: p => anatomy(p,organs)});
        include('deployment','Deployment and services','deployment');
        const docs = viewOf(snap,'docs');
        if (docs?.nodes.some(n=>n.kind==='doc')) chapters.push({name:'Project documents',read:p=>documents(p,docs)});
        reader.hidden = false;
        el.graph.parentElement.classList.add('reading-book');
        el.legend.hidden = true;
        el.crumbs.replaceChildren(bookSwitch(true));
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
