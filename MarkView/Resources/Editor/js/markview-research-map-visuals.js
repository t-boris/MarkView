// Research map: what a node shows instead of its title (the first Mermaid fence or Markdown image of its description) and
// the picture beside its icon.
(function (A) {
    'use strict';
    if (!A.ready) return;   // the page has no editor area, or no layout engine (the first part returned early): nothing to set up
    const { h } = A;
    // Globals other scripts of the page put on the window.
    const page = /** @type {any} */ (window);
    Object.assign(A, { diagramSourceOf, fillVisual, imageOf, imageURL, setThumb, visualOf, withDiagram, withImage });

    // ---- diagram and image nodes (REQ-012, DEC-013) --------------------------------------------------------------------------------
    // A node with `visual` "diagram" or "image" shows the first ```mermaid fence or the first Markdown image of its description
    // instead of its title. The content stays in the description (Markdown), so View, Source and the report show it too.
    // diagramSourceOf / imageOf mirror ResearchMap.diagramSource / imageSource in Swift; a web test feeds both the same text.
    const vis = { cache: new Map(), queue: Promise.resolve(), counter: 0 };

    function fenceOf(text) {
        const lines = String(text || '').split('\n');
        for (let i = 0; i < lines.length; i++) {
            const t = lines[i].trim();
            if (t.indexOf('```') !== 0 || t.slice(3).trim().toLowerCase() !== 'mermaid') continue;
            for (let j = i + 1; j < lines.length; j++) {
                if (lines[j].trim().indexOf('```') === 0) return { from: i, to: j, lines: lines, source: lines.slice(i + 1, j).join('\n').trim() };
            }
            return null;
        }
        return null;
    }
    function diagramSourceOf(text) { const f = fenceOf(text); return f && f.source ? f.source : null; }
    function imageOf(text) {
        const s = String(text || '');
        const open = s.indexOf('![');
        if (open < 0) return null;
        const mid = s.indexOf('](', open + 2);
        if (mid < 0) return null;
        const close = s.indexOf(')', mid + 2);
        if (close < 0) return null;
        const alt = s.slice(open + 2, mid);
        let src = s.slice(mid + 2, close).trim();
        const space = src.indexOf(' ');
        if (space >= 0) src = src.slice(0, space);
        if (alt.indexOf('\n') >= 0 || !src) return null;
        return { alt: alt, src: src, from: open, to: close + 1 };
    }
    /** `text` with its first Mermaid fence replaced by `source` (an empty source removes the fence); with no fence, the new one goes first. */
    function withDiagram(text, source) {
        const body = String(source || '').split('\n').filter(function (line) { return line.trim().indexOf('```') !== 0; }).join('\n').replace(/\s+$/, '');
        const fence = body ? ['```mermaid'].concat(body.split('\n'), ['```']) : [];
        const f = fenceOf(text);
        if (f) {
            const lines = f.lines.slice();
            lines.splice(f.from, f.to - f.from + 1, ...fence);
            return lines.join('\n');
        }
        if (!fence.length) return String(text || '');
        return fence.join('\n') + (String(text || '').trim() ? '\n\n' + text : '');
    }
    /** `text` with its first Markdown image replaced by one for `src` (an empty address removes it); with none, the new one goes first. */
    function withImage(text, alt, src) {
        const s = String(text || '');
        const address = String(src || '').trim().replace(/ /g, '%20').replace(/\)/g, '%29');
        const markdown = address ? '![' + String(alt || '').replace(/[\[\]\n]/g, ' ').trim() + '](' + address + ')' : '';
        const found = imageOf(s);
        if (found) return s.slice(0, found.from) + markdown + s.slice(found.to);
        if (!markdown) return s;
        return markdown + (s.trim() ? '\n\n' + s : '');
    }
    /** What a node shows in place of its title, or null (a text node, or a visual with nothing to show yet). */
    function visualOf(node) {
        if (!node || !node.visual) return null;
        if (node.visual === 'diagram') {
            const source = diagramSourceOf(node.description);
            return source ? { kind: 'diagram', source: source } : null;
        }
        if (node.visual === 'image') {
            const image = imageOf(node.description);
            return image ? { kind: 'image', alt: image.alt, src: image.src } : null;
        }
        return null;
    }
    /** The address the page can load for a picture: web and data addresses as written, a project path through the document files. */
    function imageURL(src) {
        const written = String(src || '').trim();
        if (!written) return null;
        if (/^(https?:|data:image\/)/i.test(written)) return written;
        if (/^[a-z][a-z0-9+.-]*:/i.test(written)) return null;
        const base = typeof state !== 'undefined' ? state.documentBaseURL : null;
        return (page.MarkViewDocumentFiles && base && page.MarkViewDocumentFiles.pictureURL(written, base)) || null;
    }
    /** The size a drawn diagram declares in its viewBox, 300 by 150 when it declares none. */
    function diagramSize(markup) {
        const doc = new DOMParser().parseFromString(markup, 'image/svg+xml').documentElement;
        const box = (doc.getAttribute('viewBox') || '').trim().split(/[\s,]+/).map(Number);
        const known = box.length === 4;
        return { w: known && box[2] > 0 ? box[2] : 300, h: known && box[3] > 0 ? box[3] : 150 };
    }
    /** One Mermaid drawing: `remember` keeps the result, a failed drawing included. */
    function renderDiagram(source, forcedTheme, remember) {
        if (!page.mermaid) return remember({ error: 'Mermaid is not available.' });
        const id = 'rmv' + (++vis.counter);
        try { page.mermaid.initialize(Object.assign({ startOnLoad: false, securityLevel: 'strict' }, forcedTheme ? { theme: forcedTheme } : page.MarkViewThemes.mermaid())); } catch (e) {
            // The drawing goes on with the setup mermaid already has.
            console.warn('[research-map] the diagram theme was not applied', e && e.name);
        }
        return Promise.resolve().then(function () { return page.mermaid.render(id, source); }).then(function (drawn) {
            const size = diagramSize(drawn.svg);
            return remember({ svg: drawn.svg, w: size.w, h: size.h });
        }).catch(function (error) {
            const junk = document.getElementById('d' + id);
            if (junk) junk.remove();
            return remember({ error: String((error && error.message) || error || 'The diagram could not be drawn.').slice(0, 300) });
        });
    }
    /** Draws Mermaid source to { svg, w, h } or { error }. Draws run one after another and are remembered per source and theme. */
    function drawDiagram(key, source, forcedTheme) {
        if (vis.cache.has(key)) return Promise.resolve(vis.cache.get(key));
        const remember = function (result) {
            vis.cache.set(key, result);
            if (vis.cache.size > 80) vis.cache.delete(vis.cache.keys().next().value);
            return result;
        };
        const run = function () { return renderDiagram(source, forcedTheme, remember); };
        const next = vis.queue.then(run, run);
        vis.queue = next.then(function () {}, function () {});
        return next;
    }
    function placeDiagram(box, result, limits) {
        box.textContent = '';
        box.classList.toggle('error', !!result.error);
        if (result.error) {
            box.appendChild(h('span', { class: 'rm-vis-note', title: result.error }, 'This diagram could not be drawn'));
            return;
        }
        const holder = document.createElement('span');
        holder.innerHTML = page.mvKit.sanitizeMermaidSvg(result.svg);
        const svg = holder.querySelector('svg');
        if (!svg) return;
        const k = Math.min(1, limits.w / result.w, limits.h / result.h);
        svg.setAttribute('width', String(Math.max(40, Math.round(result.w * k))));
        svg.setAttribute('height', String(Math.max(24, Math.round(result.h * k))));
        svg.style.maxWidth = '100%';
        svg.style.height = 'auto';
        box.appendChild(svg);
    }
    /** A diagram in `box`: drawn at once when it is remembered, else after a note that it is being drawn. */
    function fillDiagram(box, key, v, limits, done) {
        if (vis.cache.has(key)) { placeDiagram(box, vis.cache.get(key), limits); return; }
        box.textContent = '';
        box.appendChild(h('span', { class: 'rm-vis-note' }, 'Drawing…'));
        drawDiagram(key, v.source).then(function (result) {
            if (box._vk !== key) return;
            placeDiagram(box, result, limits);
            if (done) done();
        });
    }
    /** `shown` is how the picture appears: its size limits, its label and what runs when it arrives. */
    function fillPicture(box, key, v, shown) {
        const { limits, label, done } = shown;
        const url = imageURL(v.src);
        box.textContent = '';
        if (!url) {
            box.classList.add('error');
            box.appendChild(h('span', { class: 'rm-vis-note' }, 'This image address is not supported'));
            return;
        }
        const img = h('img', { alt: v.alt || label, draggable: 'false' });
        img.style.maxWidth = limits.w + 'px';
        img.style.maxHeight = limits.h + 'px';
        img.addEventListener('load', function () { if (box._vk === key && done) done(); });
        img.addEventListener('error', function () {
            if (box._vk !== key) return;
            box.classList.add('error');
            box.textContent = '';
            box.appendChild(h('span', { class: 'rm-vis-note', title: v.src }, 'This image could not be loaded'));
            if (done) done();
        });
        box.appendChild(img);
        img.src = url;
    }
    /**
     * Shows a visual in `box` (the card or the panel preview). `done` runs when a drawing or a picture arrives later than this call
     * (the card then measures itself again). The same visual in the same theme is not drawn twice.
     */
    function fillVisual(box, v, limits, label, done) {
        const key = v.kind + '\n' + (v.kind === 'diagram' ? v.source : v.src) + '\n' + page.MarkViewThemes.signature();
        if (box._vk === key) return;
        box._vk = key;
        box.setAttribute('role', 'img');
        box.setAttribute('aria-label', label);
        box.classList.remove('error');
        if (v.kind === 'diagram') fillDiagram(box, key, v, limits, done);
        else fillPicture(box, key, v, { limits: limits, label: label, done: done });
    }

    /** Shows the picture of a node (REQ-017) in the thumbnail of its card; a picture that cannot be loaded leaves no gap. */
    function setThumb(entry, id, address) {
        const url = address ? imageURL(address) : null;
        const key = url || '';
        if (entry.thumb._key === key) return;
        entry.thumb._key = key;
        if (!url) {
            entry.thumb.hidden = true;
            entry.thumb.removeAttribute('src');
            return;
        }
        entry.thumb.hidden = false;
        entry.thumb.onload = function () { A.remeasure(id); };
        entry.thumb.onerror = function () {
            entry.thumb.hidden = true;
            const node = A.nodeById(id);
            entry.lead.hidden = !node || (node.number == null && !node.icon);
            A.remeasure(id);
        };
        entry.thumb.src = url;
    }
})(/** @type {any} */ (window).MVResearchMapView);
