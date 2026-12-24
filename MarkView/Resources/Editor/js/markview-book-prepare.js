/* Book layout: the chapters built from the sources, their diagrams and pictures, and the texts native code reads and replaces. */
(() => {
    'use strict';
    const {source, pages, state, isDocument, node, slug, escapeHtml, aliasKey, sanitizeBookHTML, sanitize, wrapLooseProse, csv,
        frontMatter, withoutFrontMatter, pictureName, longDate} = window.MVBook;

    // A diagram is scaled to the page as a whole. Some diagram types (a Sankey diagram, a Gantt chart) are drawn at a fixed size with
    // no viewBox, so a box narrower than the drawing would cut it instead of scaling it, and a drawing may extend past its viewBox:
    // the viewBox is made to hold everything that is drawn. A small diagram keeps (about) its natural size instead of being
    // stretched over the whole page width.
    // The drawn extent of a diagram; null when it cannot be measured, and the sizes it declares are used instead.
    function drawnBox(drawing) { try { return drawing.getBBox(); } catch (error) { return null; } }
    const hasArea = box => !!box && box.width > 0 && box.height > 0;
    // Gives a fixed-size drawing a viewBox; false when there is nothing to make one from.
    function createViewBox(drawing, drawn) {
        const w = parseFloat(drawing.getAttribute('width')), h = parseFloat(drawing.getAttribute('height')), fixed = !/%$/.test(drawing.getAttribute('width') || '');
        if (fixed && w > 0 && h > 0) drawing.setAttribute('viewBox', '0 0 ' + w + ' ' + h);
        else if (hasArea(drawn)) drawing.setAttribute('viewBox', [drawn.x, drawn.y, drawn.width, drawn.height].join(' '));
        else return false;
        return true;
    }
    function growViewBox(drawing, box, drawn) {
        const left = Math.min(box.x, drawn.x), top = Math.min(box.y, drawn.y);
        const right = Math.max(box.x + box.width, drawn.x + drawn.width), bottom = Math.max(box.y + box.height, drawn.y + drawn.height);
        if (right - left > box.width + 2 || bottom - top > box.height + 2) drawing.setAttribute('viewBox', [left, top, right - left, bottom - top].join(' '));
    }
    function fitDiagram(drawing) {
        let box = drawing.viewBox && drawing.viewBox.baseVal;
        const drawn = drawnBox(drawing);
        if (!box || !box.width) {
            if (!createViewBox(drawing, drawn)) return;
            box = drawing.viewBox.baseVal;
        }
        if (hasArea(drawn)) growViewBox(drawing, box, drawn);
        drawing.removeAttribute('height');
        drawing.style.width = Math.min(drawing.viewBox.baseVal.width * 0.85, state.width - 112) + 'px';
    }
    function configure(o) {
        state.options = o; state.width = o.paper === 'a4Landscape' ? 842 : o.paper === 'letter' ? 612 : 595;
        state.height = o.paper === 'a4Landscape' ? 595 : o.paper === 'letter' ? 792 : 842; state.bodyHeight = state.height - 138;
        for (const [key, value] of [['--w',state.width],['--h',state.height],['--body-h',state.bodyHeight]]) document.documentElement.style.setProperty(key, value + 'px');
        source.style.width = (state.width - 112) + 'px'; document.body.className = o.theme + (o.mode === 'document' ? ' document' : '');
    }
    const formats = new Map([
        ['markdown', c => md.render(withoutFrontMatter(c.text))],
        ['html', c => new DOMParser().parseFromString(c.text, 'text/html').body.innerHTML],
        ['image', c => `<figure><img src="${escapeHtml(c.url)}" alt="${escapeHtml(c.title)}"><figcaption>${escapeHtml(c.title)}</figcaption></figure>`],
        ['csv', c => csv(c.text, ',')],
        ['tsv', c => csv(c.text, '\t')],
        ['code', c => '<pre><code>' + escapeHtml(c.text) + '</code></pre>']
    ]);
    function plainTextHTML(text) {
        return text.split(/\n\s*\n/).map(p => '<p>' + escapeHtml(p).replace(/\n/g, '<br>') + '</p>').join('');
    }
    function chapterHTML(c) {
        const render = formats.get(c.format);
        return render ? render(c) : plainTextHTML(c.text);
    }
    // The address a source names, resolved against its file; null when it is not an address, and the link stays a link.
    function embeddedAddress(target, base) {
        try { return new URL(target, base).href; } catch { return null; }
    }
    function embedPictures(root, c) {
        for (const link of root.querySelectorAll('a.wikilink-embed')) {
            const target = link.getAttribute('data-wikilink') || '';
            if (!/\.(png|jpe?g|gif|webp|svg|tiff?|heic|bmp)$/i.test(target)) continue;
            const href = embeddedAddress(target, c.url);
            if (!href) continue;
            const img = node('img'); img.src = href; img.alt = link.textContent.replace(/^📎\s*/, ''); link.replaceWith(img);
        }
    }
    // The title comes from the front matter, else from a heading that opens the document, else from the file name.
    function documentTitle(meta, heading, c) {
        return meta.title || (heading && heading.textContent.trim()) || c.title;
    }
    function documentMetaOf(meta, heading, c) {
        return {
            title: documentTitle(meta, heading, c),
            subtitle: meta.subtitle || meta.description || '',
            author: meta.author || state.options.author || '',
            date: longDate(meta.date, state.options.locale)
        };
    }
    function applyDocumentMeta(root, c) {
        const meta = c.format === 'markdown' ? frontMatter(c.text) : {};
        const lead = root.firstElementChild, heading = lead && lead.tagName === 'H1' ? lead : null;
        state.documentMeta = documentMetaOf(meta, heading, c);
        if (heading && heading.textContent.trim() === state.documentMeta.title) heading.remove();
        state.options.title = state.documentMeta.title;
    }
    function addChapterHeader(root, c, index) {
        const first = root.querySelector('h1');
        if (first && first.textContent.trim() === c.title.trim()) first.remove();
        const header = node('header', 'chapter-header'); header.id = c.id;
        header.append(node('div', 'chapter-kicker', String(index + 1).padStart(2, '0')), node('h1', '', c.title));
        const path = node('div', 'chapter-path', c.path); path.setAttribute('data-no-transform', 'true'); header.append(path); root.prepend(header);
        state.aliases.set(aliasKey(c.url), c.id); state.aliases.set(aliasKey(c.url, slug(c.title)), c.id);
        return header;
    }
    function registerAnchors(root, c, header) {
        const used = new Map();
        root.querySelectorAll('h1,h2,h3,h4,h5,h6,[id]').forEach((el, i) => {
            if (el === header) return;
            const old = el.id, base = /^H[1-6]$/.test(el.tagName) ? slug(el.textContent) : old || 'anchor-' + i;
            const n = used.get(base) || 0; used.set(base, n + 1); const anchor = base + (n ? '-' + n : '');
            el.id = c.id + '-' + anchor;
            if (old) state.aliases.set(aliasKey(c.url, old), el.id);
            state.aliases.set(aliasKey(c.url, anchor), el.id);
        });
    }
    function buildChapter(c, index) {
        const root = node('article');
        root.innerHTML = sanitizeBookHTML(chapterHTML(c)); sanitize(root); wrapLooseProse(root);
        embedPictures(root, c);
        root.querySelectorAll('p,li,h1,h2,h3,h4,h5,h6,td,th,blockquote').forEach(el => el.dir = 'auto');
        let header = null;
        if (isDocument()) applyDocumentMeta(root, c);
        else header = addChapterHeader(root, c, index);
        registerAnchors(root, c, header);
        root.dataset.chapter = c.id; source.append(root);
        return {...c, root};
    }
    async function renderDiagram(block) {
        let svg;
        try { ({svg} = await mermaid.render('diagram-' + Math.random().toString(36).slice(2), block.textContent)); }
        catch (error) {
            // A document with one broken diagram is still worth printing: its source stays visible where the picture would be.
            if (!isDocument()) throw error;
            state.warnings.push('A diagram could not be drawn and is shown as its source.');
            return;
        }
        const div = node('div', 'mermaid'); div.innerHTML = window.mvKit.sanitizeMermaidSvg(svg); block.parentElement.replaceWith(div);
    }
    // Render diagrams with the same bundled engine as the editor; no network dependency.
    async function renderDiagrams(theme) {
        mermaid.initialize({startOnLoad:false, theme:theme === 'midnight' ? 'dark' : 'neutral', securityLevel:'strict'});
        // Every diagram puts a <style> element into the page, and WebKit then restyles every element that is displayed: with the
        // document hidden a diagram costs the same in a document of one page and of five hundred (BUG-105).
        const diagrams = [...source.querySelectorAll('pre > code.language-mermaid')];
        if (diagrams.length) source.style.display = 'none';
        try {
            for (const block of diagrams) await renderDiagram(block);
        } finally { source.style.display = ''; }
    }
    function highlightCode() {
        if (!window.Prism) return;
        for (const code of source.querySelectorAll('pre > code[class*="language-"]')) {
            const language = (/language-([\w+-]+)/.exec(code.className) || [])[1];
            if (language && Prism.languages[language]) Prism.highlightElement(code, false);
        }
    }
    function pictureAddress(img, base) {
        try { return new URL(img.getAttribute('src'), base).href; } catch (error) { if (!isDocument()) throw error; return null; }
    }
    // A picture without a usable address does not stop the printing of a document: a note takes its place.
    function noteUnreadablePicture(img) {
        const name = (img.getAttribute('src') || img.getAttribute('alt') || 'picture').slice(0, 60);
        state.warnings.push('A picture could not be read: ' + name);
        img.replaceWith(node('span', 'missing-image', 'Picture not available: ' + name));
    }
    function registerPicture(img, chapter, registry) {
        const url = pictureAddress(img, chapter.url);
        if (isDocument() && (!url || !img.getAttribute('src'))) { noteUnreadablePicture(img); return; }
        let id = registry.ids.get(url);
        if (!id) { id = 'asset-' + registry.assets.length; registry.ids.set(url, id); registry.assets.push({id, url}); }
        img.dataset.asset = id; img.dataset.name = pictureName(url); img.removeAttribute('src');
    }
    // Every picture of the chapters, each address once, for native code to load.
    function collectAssets() {
        const registry = {assets: [], ids: new Map()};
        for (const c of state.chapters) for (const img of c.root.querySelectorAll('img')) registerPicture(img, c, registry);
        return registry.assets;
    }
    async function prepare(input, o) {
        configure(o); source.replaceChildren(); pages.replaceChildren(); state.warnings = []; state.aliases = new Map();
        state.chapters = input.map(buildChapter);
        await renderDiagrams(o.theme);
        if (isDocument()) for (const drawing of source.querySelectorAll('.mermaid > svg')) fitDiagram(drawing);
        if (isDocument()) highlightCode();
        const assets = collectAssets();
        await document.fonts.ready;
        return {assets};
    }
    // A picture that cannot be read does not stop the printing of a document: a note takes its place.
    function replaceMissingPicture(img) {
        const name = img.dataset.name && img.dataset.name !== 'embedded picture' ? img.dataset.name : (img.getAttribute('alt') || 'picture');
        state.warnings.push('A picture could not be read: ' + name);
        img.replaceWith(node('span', 'missing-image', 'Picture not available: ' + name));
    }
    async function loadPicture(img, value) {
        if (!value && isDocument()) { replaceMissingPicture(img); return; }
        img.src = value;
        if (!img.src) throw Error('An image was not loaded.');
        try { await img.decode(); } catch (error) { if (isDocument()) { replaceMissingPicture(img); return; } throw error; }
    }
    async function assets(values) {
        for (const img of source.querySelectorAll('img[data-asset]')) await loadPicture(img, values[img.dataset.asset]);
        // One unambiguous island protects the complete nested KaTeX representation.
        for (const math of source.querySelectorAll('.math-inline,.math-block')) {
            const wrapper = node('book-preserve'); math.replaceWith(wrapper); wrapper.append(math);
        }
        await document.fonts.ready;
        return state.chapters.map(c => ({id:c.id, html:c.root.innerHTML}));
    }
    function setChapter(id, html) {
        const c = state.chapters.find(x => x.id === id); if (!c) throw Error('Unknown chapter.');
        c.root.innerHTML = sanitizeBookHTML(html); sanitize(c.root);
    }
    function snapshot() {
        return state.chapters.map(c => ({id:c.id, html:c.root.innerHTML, text:c.root.textContent, title:c.root.querySelector('.chapter-header h1').textContent}));
    }
    function prosePassages(id) {
        const c = state.chapters.find(x => x.id === id); if (!c) throw Error('Unknown chapter.');
        return [...c.root.querySelectorAll('p,li,blockquote')]
            .filter(el => !el.closest('table,pre,code,book-preserve,.footnotes,.footnote-item,.chapter-header') && !el.querySelector('p,li,blockquote'))
            .map((el,index) => { const key='p'+index; el.dataset.bookPassage=key; return {id:key,html:el.innerHTML}; });
    }
    function setPassage(chapter, id, html) {
        const c = state.chapters.find(x => x.id === chapter), el = c?.root.querySelector('[data-book-passage="'+id+'"]');
        if (!el) throw Error('Unknown prose passage.'); el.innerHTML = sanitizeBookHTML(html); sanitize(el);
    }

    Object.assign(window.MVBook, {prepare, assets, setChapter, snapshot, prosePassages, setPassage});
})();
