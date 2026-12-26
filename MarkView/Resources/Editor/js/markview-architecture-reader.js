// Project book: chapters about the program with diagrams drawn from its code. The diagrams and source links come from
// Swift (window.setBook); the assistant writes each chapter's text, which arrives as it is written.
(function (A) {
    'use strict';
    if (!A.ready) return;
    const { el, ui, post } = A;
    const reader = document.createElement('div');
    reader.className = 'project-reader';
    reader.hidden = true;
    el.graph.parentElement.append(reader);

    // Fills and strokes by what a block does (LivingMap.Brick.kind).
    const KINDS = ['#e8833a', '#c9a400', '#6a5fd6', '#1f9d63', '#d6455a', '#138fb8', '#8b95a5'];
    const SVG = 'http://www.w3.org/2000/svg';
    /** The last book received, the X-Ray it was asked for, and whether the person stopped the writing. */
    let book = null, asked = '', stopped = false, root = null, figureNumber = 0;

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
    function svgNode(parent, tag, attributes = {}, title = '') {
        const element = document.createElementNS(SVG, tag);
        for (const [key, value] of Object.entries(attributes)) element.setAttribute(key, String(value));
        if (title) element.textContent = title;
        parent.append(element);
        return element;
    }
    function open(site) { post('openFile', { path: site.path, line: site.line || 1 }); }
    function clickable(element, site) {
        if (!site.path) return;
        element.classList.add('book-link');
        element.addEventListener('click', () => open(site));
        svgNode(element, 'title', {}, site.path + ':' + (site.line || 1));
    }
    const short = (text, width) => text.length > width ? text.slice(0, width - 1) + '…' : text;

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
        el.legend.hidden = ui.view === 'process' || ui.view === 'living';
        ui.graphKey = null;
    }

    function canvas(parent, width, height) {
        const svg = svgNode(parent, 'svg', { viewBox: `0 0 ${width} ${height}`, role: 'img' });
        // A wide diagram scrolls instead of shrinking its text away.
        if (width > 900) svg.style.minWidth = Math.round(width * 0.8) + 'px';
        const marker = 'book-arrow-' + (++figureNumber);
        const head = svgNode(svgNode(svg, 'defs'), 'marker', { id: marker, viewBox: '0 0 10 10', refX: 9, refY: 5,
            markerUnits: 'userSpaceOnUse', markerWidth: 10, markerHeight: 10, orient: 'auto' });
        svgNode(head, 'path', { d: 'M0 0L10 5L0 10z', class: 'book-arrowhead' });
        return { svg, arrow: `url(#${marker})` };
    }
    function box(svg, node, x, y, width, height) {
        const group = svgNode(svg, 'g');
        const rect = svgNode(group, 'rect', { x, y, width, height, rx: 8, class: 'book-box' });
        if (node.color >= 0 && KINDS[node.color]) rect.style.stroke = KINDS[node.color];
        const room = Math.floor(width / 7.2);
        svgNode(group, 'text', { x: x + width / 2, y: y + height / 2 + (node.sub ? -3 : 4), 'text-anchor': 'middle', class: 'book-name' },
            short(node.title, room));
        if (node.sub) {
            svgNode(group, 'text', { x: x + width / 2, y: y + height / 2 + 13, 'text-anchor': 'middle', class: 'book-sub' },
                short(node.sub, Math.floor(width / 6)));
        }
        clickable(group, node);
        return group;
    }
    function line(svg, arrow, d, edge, weight, label, x, y) {
        const group = svgNode(svg, 'g');
        const path = svgNode(group, 'path', { d, class: 'book-edge', 'stroke-width': weight });
        if (arrow) path.setAttribute('marker-end', arrow);
        if (label) svgNode(group, 'text', { x, y, 'text-anchor': 'middle', class: 'book-label' }, short(label, 40));
        clickable(group, edge);
    }

    /** Boxes in the columns the data gives, arrows between them. */
    function graph(parent, figure) {
        const columns = [...new Set(figure.nodes.map(n => n.column))].sort((a, b) => a - b);
        const stacks = columns.map(c => figure.nodes.filter(n => n.column === c));
        const width = Math.max(900, columns.length * 220);
        const slot = width / columns.length, w = Math.min(250, slot - (columns.length < 3 ? 60 : 90)), h = 44, step = 60;
        const height = Math.max(...stacks.map(s => s.length)) * step + 10;
        const at = new Map();
        stacks.forEach((stack, i) => stack.forEach((node, j) => {
            const x = columns.length === 1 ? (width - w) / 2 - 40
                : i === 0 ? 4 : i === columns.length - 1 ? width - w - 4 : slot * i + (slot - w) / 2;
            at.set(node.id, { node, x, y: (height - stack.length * step) / 2 + j * step + 8 });
        }));
        const { svg, arrow } = canvas(parent, width, height);
        const most = Math.max(1, ...figure.edges.map(e => e.weight));
        for (const edge of figure.edges) {
            const a = at.get(edge.from), b = at.get(edge.to);
            if (!a || !b) continue;
            const weight = 1.1 + (most > 1 ? 3.5 * edge.weight / most : 0);
            const forward = b.x > a.x, same = Math.abs(b.x - a.x) < 1;
            const x1 = a.x + (forward || same ? w : 0), x2 = b.x + (forward ? 0 : w), y1 = a.y + h / 2, y2 = b.y + h / 2;
            const bend = same ? 60 : (x2 - x1) / 2;
            const d = `M${x1} ${y1} C${x1 + bend} ${y1} ${same ? x2 + bend : x2 - bend} ${y2} ${x2} ${y2}`;
            line(svg, arrow, d, edge, weight, edge.label, same ? x1 + 46 : (x1 + x2) / 2, (y1 + y2) / 2 - 5);
        }
        for (const { node, x, y } of at.values()) box(svg, node, x, y, w, h);
    }

    /** Parts on a circle, thicker lines for more calls. */
    function ring(parent, figure) {
        const width = 900, height = 450;
        const { svg } = canvas(parent, width, height);
        const at = new Map(figure.nodes.map((node, i) => {
            const angle = 2 * Math.PI * i / figure.nodes.length - Math.PI / 2;
            return [node.id, { node, x: width / 2 + 340 * Math.cos(angle), y: height / 2 + 185 * Math.sin(angle) }];
        }));
        const most = Math.max(1, ...figure.edges.map(e => e.weight));
        for (const edge of figure.edges) {
            const a = at.get(edge.from), b = at.get(edge.to);
            if (a && b) line(svg, '', `M${a.x} ${a.y}L${b.x} ${b.y}`, edge, 1 + 11 * edge.weight / most, '', 0, 0);
        }
        for (const { node, x, y } of at.values()) box(svg, node, x - 100, y - 25, 200, 50);
    }

    function sequence(parent, figure) {
        const slot = Math.max(180, 900 / Math.max(1, figure.nodes.length));
        const width = slot * figure.nodes.length, height = 70 + figure.edges.length * 44;
        const { svg, arrow } = canvas(parent, width, height);
        const at = new Map(figure.nodes.map((node, i) => [node.id, slot * i + slot / 2]));
        for (const x of at.values()) svgNode(svg, 'path', { d: `M${x} 48V${height - 6}`, class: 'book-lifeline' });
        for (const node of figure.nodes) box(svg, node, at.get(node.id) - (slot - 16) / 2, 8, slot - 16, 40);
        figure.edges.forEach((edge, i) => {
            const a = at.get(edge.from), b = at.get(edge.to), y = 82 + i * 44;
            if (a === undefined || b === undefined) return;
            const self = a === b, right = a + 34 > width - 90;
            const d = self ? `M${a} ${y - 14}h${right ? -34 : 34}v16h${right ? 34 : -34}` : `M${a} ${y}H${b}`;
            const x = self ? a + (right ? -90 : 90) : (a + b) / 2;
            line(svg, arrow, d, edge, 1.4, `${i + 1}. ${edge.label}()`, x, self ? y - 2 : y - 7);
        });
    }

    function cards(parent, figure) {
        const grid = add(parent, 'div', '', 'book-cards');
        for (const card of figure.cards) {
            const item = add(grid, 'div', '', 'book-card');
            if (card.path) button(item, card.title, () => open(card), 'book-card-title');
            else add(item, 'strong', card.title, 'book-card-title');
            if (card.sub) add(item, 'small', card.sub);
            if (card.rows.length) {
                const list = add(item, 'ul');
                for (const row of card.rows) add(list, 'li', row);
            }
            if (card.details) {
                const more = add(item, 'details');
                add(more, 'summary', 'Text from the code');
                add(more, 'pre', card.details);
            }
        }
    }

    function bars(parent, figure) {
        const peak = Math.max(1, ...figure.bars.map(b => b.value));
        for (const item of figure.bars) {
            const row = add(parent, 'div', '', 'book-bar');
            add(row, 'span', item.label);
            const bar = add(row, 'i');
            bar.style.width = (item.value * 100 / peak) + '%';
            if (KINDS[item.color]) bar.style.background = KINDS[item.color];
            add(row, 'b', item.value.toLocaleString());
        }
    }

    const drawers = { graph, ring, sequence, cards, bars };
    function figureElement(data) {
        const figure = document.createElement('figure');
        add(figure, 'h3', data.title);
        const body = add(figure, 'div', '', 'book-drawing');
        drawers[data.type]?.(body, data);
        if (data.caption) add(figure, 'figcaption', data.caption);
        return figure;
    }

    /** The assistant's Markdown, sanitized. Its only links are source ids of the chapter; any other is plain text. */
    function prose(chapter) {
        const win = /** @type {any} */ (window);
        const wrap = document.createElement('div');
        wrap.className = 'book-markdown';
        const renderer = win.markdownit ? win.markdownit({ html: false, linkify: false, breaks: false }) : null;
        if (!renderer || !win.mvKit?.sanitizeHtml) {
            add(wrap, 'p', chapter.text);
            return wrap;
        }
        wrap.innerHTML = win.mvKit.sanitizeHtml(renderer.render(chapter.text), 'markdown');
        const sources = new Map(chapter.sources.map(s => [s.id, s]));
        wrap.querySelectorAll('img').forEach(image => image.remove());
        wrap.querySelectorAll('a').forEach(link => {
            const source = sources.get((link.getAttribute('href') || '').replace(/^#/, ''));
            if (!source) { link.replaceWith(...Array.from(link.childNodes)); return; }
            link.title = source.path + ':' + source.line;
            link.addEventListener('click', event => { event.preventDefault(); open(source); });
        });
        return wrap;
    }

    /** The text with the diagrams spread through it, the first one after the opening paragraphs. */
    function body(page, chapter) {
        const blocks = chapter.text ? Array.from(prose(chapter).children) : [];
        const figures = chapter.figures;
        const text = add(page, 'div', '', 'book-markdown');
        const every = Math.max(1, Math.floor((blocks.length - 1) / Math.max(1, figures.length)));
        let drawn = 0;
        blocks.forEach((block, i) => {
            text.append(block);
            if (i >= 1 && (i - 1) % every === 0 && drawn < figures.length) text.append(figureElement(figures[drawn++]));
        });
        for (const figure of figures.slice(drawn)) page.append(figureElement(figure));
    }

    function status(page) {
        if (!book?.writing) return;
        const bar = add(page, 'div', '', 'book-status');
        add(bar, 'span', `Writing the book: ${book.done} of ${book.total} chapters`);
        const progress = add(bar, 'progress');
        progress.max = book.total || 1;
        progress.value = book.done;
        button(bar, 'Stop', () => { stopped = true; post('bookStop', {}); }, 'book-action');
    }

    function request() {
        stopped = false;
        post('bookBuild', {});
    }

    function render() {
        const scroll = reader.querySelector('article')?.scrollTop ?? ui.bookScroll ?? 0;
        reader.replaceChildren();
        const toc = add(reader, 'nav'), page = add(reader, 'article');
        page.tabIndex = 0;
        add(toc, 'strong', 'Contents');
        const chapters = book?.chapters || [];
        if (!chapters.length) {
            add(page, 'h1', 'Project book');
            if (book?.error) {
                add(page, 'p', book.error);
                button(page, 'Try again', request, 'book-action');
            } else {
                add(page, 'p', ui.payload?.busy ? 'The book is written when the analysis has finished.' : 'Reading the code…');
            }
            return;
        }
        const index = Math.max(0, Math.min(ui.bookPage || 0, chapters.length - 1));
        const chapter = chapters[index];
        const show = i => { ui.bookPage = i; ui.bookScroll = 0; render(); reader.querySelector('article').scrollTop = 0; };
        chapters.forEach((c, i) => {
            const item = button(toc, String(i + 1).padStart(2, '0') + '   ' + c.title, () => show(i), i === index ? 'current' : '');
            if (!c.text && !c.error && book.writing) item.classList.add('pending');
        });
        status(page);
        add(page, 'div', `${book.title}     /     ${String(index + 1).padStart(2, '0')}`, 'book-kicker');
        add(page, 'h1', chapter.title);
        if (!chapter.text) {
            if (chapter.error) add(page, 'p', 'The text of this chapter was not written: ' + chapter.error, 'book-note');
            else add(page, 'p', book.writing ? 'The assistant is writing this chapter…' : 'This chapter has no text yet.', 'book-note');
            if (!book.writing) button(page, 'Write the missing chapters', request, 'book-action');
        }
        body(page, chapter);
        if (chapter.sources.length) {
            const places = add(page, 'details', '', 'book-sources');
            add(places, 'summary', `Code behind this chapter (${chapter.sources.length})`);
            for (const source of chapter.sources) {
                button(places, `${source.label} — ${source.path}:${source.line}`, () => open(source), 'book-source');
            }
        }
        const footer = add(page, 'footer');
        if (index) button(footer, '← ' + chapters[index - 1].title, () => show(index - 1));
        if (index + 1 < chapters.length) button(footer, chapters[index + 1].title + ' →', () => show(index + 1));
        page.scrollTop = scroll;
    }

    function openReader(snap) {
        const current = ui.payload?.root || '';
        if (current !== root) { root = current; book = null; asked = ''; stopped = false; }
        // A new scan or analysis may change chapters; unchanged ones come from the cache.
        const version = `${snap.scannedAt}|${snap.enrichedAt || ''}`;
        if (version !== asked && !stopped && !book?.writing && !ui.payload?.busy) {
            asked = version;
            post('bookBuild', {});
        }
        reader.hidden = false;
        el.graph.parentElement.classList.add('reading-book');
        el.legend.hidden = true;
        el.crumbs.replaceChildren(bookSwitch(true));
        render();
    }

    /** @type {any} */ (window).setBook = function (projectRoot, payload) {
        if (projectRoot !== (ui.payload?.root || '')) return;
        root = projectRoot;
        book = payload;
        if (!reader.hidden) render();
    };
    Object.assign(A, { closeReader, openReader, bookSwitch, readerVisible: () => !reader.hidden });
})(window['MVArchitecture']);
