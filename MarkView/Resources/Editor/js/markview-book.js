/* Book layout: the whole book laid out (cover, chapters, contents, links) and the entry points native code calls. */
(() => {
    'use strict';
    const {source, pages, state, isDocument, node, slug, canonical, aliasKey, page, fits, yieldLayout, flow, keepsWithNext} = window.MVBook;

    // A wiki link names a chapter by its path without the extension, with an optional heading.
    function wikiAddress(chapter, raw) {
        const [name, hash = ''] = raw.split('#');
        const target = name ? state.chapters.find(x => x.path.replace(/\.[^.]+$/, '').endsWith(name)) : chapter;
        return target ? target.url + (hash ? '#' + slug(hash) : '') : raw;
    }
    // The anchor inside the book a link leads to; a link may name a chapter's file without its extension.
    function bookTarget(u) {
        const anchor = decodeURIComponent(u.hash.slice(1));
        const target = state.aliases.get(aliasKey(u.href, anchor));
        if (target || /\.[a-z0-9]+$/i.test(u.pathname)) return target;
        const found = state.chapters.find(x => canonical(x.url).replace(/\.[^.]+$/, '') === canonical(u.href));
        return found ? state.aliases.get(aliasKey(found.url, anchor)) : target;
    }
    function mapLink(a, chapter, address) {
        const raw = a.hasAttribute('data-wikilink') ? wikiAddress(chapter, address) : address;
        const u = new URL(raw, chapter.url), target = bookTarget(u);
        if (target) { a.dataset.target = target; a.setAttribute('href', '#' + target); }
        else if (['http:','https:','mailto:','tel:'].includes(u.protocol)) { a.dataset.external = u.href; a.href = u.href; }
        else { a.removeAttribute('href'); a.classList.add('unresolved'); state.warnings.push('Link target outside this book: ' + raw); }
    }
    function mapLinks() {
        for (const c of state.chapters) for (const a of c.root.querySelectorAll('a')) {
            let raw = a.getAttribute('data-wikilink') || a.getAttribute('href'); if (!raw) continue;
            try { mapLink(a, c, raw); }
            catch { a.removeAttribute('href'); state.warnings.push('An invalid source link could not be exported.'); }
        }
    }
    // The title and the subtitle are set in white on the colour band: a long title is set smaller until they fit the band.
    function fitCoverTitle(cover) {
        const title = state.current.querySelector('h1'), last = state.current.querySelector('.subtitle') || title, band = cover.getBoundingClientRect().top + state.height * 0.5;
        for (let size = 44; size > 20 && last.getBoundingClientRect().bottom > band - 34; size -= 2) title.style.fontSize = size + 'px';
    }
    function documentCover(cover, labels) {
        const meta = state.documentMeta;
        const title = meta.title.length > 180 ? meta.title.slice(0, 179).trimEnd() + '…' : meta.title;
        state.current.append(node('div','cover-kicker', labels.document), node('h1','', title));
        if (meta.subtitle) state.current.append(node('div','subtitle', meta.subtitle));
        const facts = node('div','cover-facts');
        if (meta.author) facts.append(node('div','author', meta.author));
        if (meta.date) facts.append(node('div','edition', meta.date));
        state.current.append(node('div','cover-rule'), facts);
        fitCoverTitle(cover);
    }
    function bookCover(labels) {
        state.current.append(node('div','cover-kicker', labels.book), node('h1','', state.options.title));
        if (state.options.author) state.current.append(node('div','author', state.options.author));
        state.current.append(node('div','cover-rule'), node('div','edition', labels.edition));
    }
    function layoutCover(labels, doc) {
        const cover = page('', doc ? 'cover document-cover' : 'cover'); cover.querySelector('.running-head').remove(); cover.querySelector('.running-foot').remove();
        if (doc) documentCover(cover, labels); else bookCover(labels);
        const tooLong = doc ? state.current.scrollHeight > state.current.clientHeight + 1 : state.current.scrollHeight > state.height - 150;
        if (tooLong) throw Error('The cover title is too long for this page. Shorten the title or use a taller page.');
    }
    // A picture, a diagram or a formula cannot be split, so the heading needs room for all of it; a table that is
    // printed whole needs room for all of it too.
    function isUnsplittable(next, nextHeight) {
        if (!next || next.nodeType !== 1) return false;
        if (next.matches('.mermaid,figure,img,.math-block')) return true;
        if (next.tagName === 'P') return !!next.querySelector('img,svg') && !next.textContent.trim();
        return next.tagName === 'TABLE' && nextHeight <= state.bodyHeight * 0.45;
    }
    // Starts a new page when a heading would be left without what follows it.
    function breakBeforeHeading(blocks, i, doc) {
        const current = state.current, bodyHeight = state.bodyHeight, b = blocks[i];
        const clone = b.cloneNode(true); current.append(clone);
        const used = current.scrollHeight; const room = bodyHeight - (clone.getBoundingClientRect().bottom - current.getBoundingClientRect().top);
        const next = blocks.slice(i + 1).find(x => x.nodeType === 1 || x.textContent.trim());
        const nextHeight = next?.getBoundingClientRect?.().height || 24;
        const unsplittable = doc && isUnsplittable(next, nextHeight);
        const needed = Math.min(nextHeight + 20, unsplittable ? bodyHeight : bodyHeight / 3);
        clone.remove(); if ((!fits() || used > bodyHeight || room < needed) && current.children.length) page();
    }
    function headingEntries(c, doc) {
        const headings = [...c.root.querySelectorAll('h1,h2,h3,h4,h5,h6')].filter(h => !h.closest('.chapter-header'));
        const base = Math.min(...headings.map(h => Number(h.tagName.slice(1))), 6);
        return headings.map(h => ({id:h.id, title:h.textContent, level:Number(h.tagName.slice(1)) - base + (doc ? 1 : 2)}));
    }
    async function layoutChapter(c, doc, outline) {
        state.currentTitle = doc ? state.documentMeta.title : c.root.querySelector('.chapter-header h1').textContent; page(); await yieldLayout();
        const blocks = [...c.root.childNodes];
        for (let i = 0; i < blocks.length; i++) {
            if (keepsWithNext(blocks[i])) breakBeforeHeading(blocks, i, doc);
            await flow(blocks[i]);
        }
        if (!doc) outline.push({id:c.id, title:state.currentTitle, level:1});
        outline.push(...headingEntries(c, doc));
    }
    // The contents pages, moved behind the cover; returns how many there are.
    async function layoutContents(listed, labels) {
        // Pagination of the contents is independent of page numbers: a fixed-width number
        // column reserves five digits before the chapter page indices are known.
        const firstTOC = pages.children.length; state.currentTitle = labels.contents; page();
        const heading = node('h1','toc-heading',labels.contents); heading.id = 'book-contents'; await flow(heading);
        for (const entry of listed) {
            const row = node('a', 'toc-row level-' + entry.level); row.dataset.target = entry.id; row.href = '#' + entry.id;
            row.append(node('span','toc-title',entry.title),node('span','dots'),node('span','toc-number','99999')); await flow(row);
        }
        const tocPages = [...pages.children].slice(firstTOC);
        const insertion = pages.children[1]; for (const p of tocPages) pages.insertBefore(p, insertion);
        return tocPages.length;
    }
    function numberPages(all, doc) {
        all.forEach((p,i) => { const n=p.querySelector('.page-number'); if(n) n.textContent = doc ? (i + 1) + ' / ' + all.length : String(i+1); });
    }
    // The running head names the section the page belongs to: the first heading on the page, else the one before it.
    function setRunningHeads(all, contentsPages, labels) {
        let section = '';
        all.forEach((p, i) => {
            const slot = p.querySelector('.running-head span:last-child');
            if (!slot || p.classList.contains('cover')) return;
            if (i <= contentsPages) { slot.textContent = labels.contents; return; }
            const heading = p.querySelector('.page-content h1, .page-content h2');
            if (heading) section = heading.textContent;
            slot.textContent = section;
        });
    }
    function findDestinations(all) {
        const destinations = new Map();
        all.forEach((p,i) => p.querySelectorAll('[id],[data-alias-ids]').forEach(el => {
            const ids = [...(el.id ? [el.id] : []), ...JSON.parse(el.dataset.aliasIds || '[]')];
            const r=el.getBoundingClientRect(), pr=p.getBoundingClientRect();
            for (const id of ids) if (!destinations.has(id)) destinations.set(id,{id,page:i,x:r.left-pr.left,y:r.top-pr.top});
        }));
        return destinations;
    }
    function fillContentsNumbers(destinations) {
        for (const a of pages.querySelectorAll('.toc-row')) {
            const target=destinations.get(a.dataset.target); if(!target) throw Error('A contents entry has no destination.');
            a.querySelector('.toc-number').textContent=String(target.page+1);
        }
    }
    function collectLinks(all) {
        const links = [];
        all.forEach((p,i) => {
            const pr=p.getBoundingClientRect();
            for (const a of p.querySelectorAll('a[data-target],a[data-external]')) for (const r of a.getClientRects()) {
                if(r.width && r.height) links.push({page:i,x:r.left-pr.left,y:r.top-pr.top,w:r.width,h:r.height,target:a.dataset.target||'',url:a.dataset.external||''});
            }
        });
        return links;
    }
    // KaTeX keeps a clipped MathML copy for accessibility. Its descendants report their full intrinsic size despite being
    // visually hidden. A radical or a stretched arrow is an SVG far wider than its box, cut by its box (overflow: hidden).
    const clippedByFormula = el => !!(el.closest('.katex .katex-mathml') || el.closest('.katex svg'));
    function overflows(el, body) {
        const r = el.getBoundingClientRect();
        return !!r.width && (r.right > body.right + 2 || r.bottom > body.bottom + 2);
    }
    const describeElement = el => el.tagName.toLowerCase() + (el.className && el.className.baseVal === undefined ? '.' + el.className : '');
    // Nothing may be clipped: the layout fails, naming the first element that leaves its page.
    function checkOverflow(all) {
        let overflow = 0, offender = '';
        all.forEach((p,i) => {
            if (p.classList.contains('cover')) return;
            const body = p.querySelector('.page-content'), br = body.getBoundingClientRect();
            for (const el of body.querySelectorAll('*')) {
                if (clippedByFormula(el) || !overflows(el, br)) continue;
                overflow++; offender ||= describeElement(el) + ' on page ' + (i + 1);
            }
        });
        if (overflow) throw Error('The layout contains overflowing content (' + offender + '). Try landscape pages; no clipped PDF was saved.');
    }
    // What native code needs of the finished pages; `placed` holds their number and where the anchors and links are.
    function layoutResult(placed, outline, withContents, labels) {
        const {width, height, options, warnings} = state, {count, destinations, links} = placed;
        const contents = withContents ? [{id:'book-contents',title:labels.contents,level:1},...outline] : outline;
        return {width,height,count,destinations:[...destinations.values()],links,outline:contents,title:options.title,author:options.author||'',warnings:[...new Set(warnings)]};
    }
    async function layout(labels) {
        await document.fonts.ready;
        // Translated markup still contains the exact same images and IDs.
        for (const img of source.querySelectorAll('img')) if (!img.complete) await img.decode();
        pages.replaceChildren(); state.current = null; mapLinks();
        const doc = isDocument();
        layoutCover(labels, doc);
        const outline = [];
        for (const c of state.chapters) await layoutChapter(c, doc, outline);
        // A short document has no use for a contents page.
        const listed = outline.filter(x => x.level <= 3);
        const withContents = !doc || (listed.length >= 4 && pages.children.length >= 4);
        const contentsPages = withContents ? await layoutContents(listed, labels) : 0;
        const all = [...pages.children];
        numberPages(all, doc);
        if (doc) setRunningHeads(all, contentsPages, labels);
        const destinations = findDestinations(all);
        fillContentsNumbers(destinations);
        const links = collectLinks(all);
        checkOverflow(all);
        source.style.visibility='hidden';
        return layoutResult({count: all.length, destinations, links}, outline, withContents, labels);
    }
    function title(value) { state.options.title = value; }
    function proseWords() {
        let count = 0;
        for (const c of state.chapters) {
            const clone = c.root.cloneNode(true);
            clone.querySelectorAll('pre,code,svg,math,book-preserve,table,.chapter-path,.chapter-kicker').forEach(n => n.remove());
            count += [...new Intl.Segmenter(undefined,{granularity:'word'}).segment(clone.textContent)].filter(x => x.isWordLike).length;
        }
        return count;
    }
    const {prepare, assets, setChapter, snapshot, prosePassages, setPassage} = window.MVBook;
    window.BookPDF = {prepare, assets, setChapter, snapshot, layout, title, proseWords, prosePassages, setPassage};
})();
