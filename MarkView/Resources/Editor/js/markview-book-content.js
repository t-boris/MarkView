/* Book layout: what a source file's text becomes before it is laid out (sanitizing, CSV, front matter, names and dates). */
(() => {
    'use strict';
    const {node} = window.MVBook;

    const mathAttributes = ['class','style','aria-hidden','xmlns','width','height','viewbox','preserveaspectratio','d','x','y','x1','y1','x2','y2','stroke-width','encoding','display','mathvariant'];
    // The inline styles KaTeX writes set sizes, offsets, spacing and colours; any other property (display, position, a background image)
    // is dropped, so markup that only claims to be a formula cannot hide, move or spoof text.
    const mathStyleProperties = new Set(['height','width','min-width','top','left','right','bottom','margin-left','margin-right','margin-top','margin-bottom','vertical-align','border-top-width','border-right-width','border-bottom-width','border-left-width','border-color','border-style','color','background-color','padding-left','padding-right','padding-top','padding-bottom']);
    function safeStyle(value) {
        const kept = [];
        for (const declaration of value.split(';')) {
            const at = declaration.indexOf(':');
            if (at < 0) continue;
            const property = declaration.slice(0, at).trim().toLowerCase(), text = declaration.slice(at + 1).trim();
            if (mathStyleProperties.has(property) && /^[-+0-9a-z.%#(), ]+$/i.test(text) && !/url|image|expression|attr|var\(|env\(|transparent/i.test(text)) kept.push(property + ':' + text);
        }
        return kept.join(';');
    }
    function sanitizeBookHTML(rawHTML) {
        return window.mvKit.sanitizeHtml(rawHTML, 'book');
    }
    const removedElements = 'script,style,iframe,object,embed,video,audio,link,meta,base,form,button,textarea,select';
    const keptAttributes = ['id','href','src','alt','title','colspan','rowspan','start','type','checked','class','data-wikilink'];
    function keepSafeStyle(element, value) {
        const style = safeStyle(value);
        if (style) element.setAttribute('style', style); else element.removeAttribute('style');
    }
    function sanitizeAttributes(element) {
        // A formula is laid out by inline styles, SVG paths and MathML attributes of the bundled KaTeX: they stay, and nothing
        // that loads a resource or runs script does.
        const inMath = element.closest('.katex,.math-inline,.math-block,.katex-display');
        for (const a of [...element.attributes]) {
            const name = a.name.toLowerCase();
            if (inMath && mathAttributes.includes(name)) {
                if (name === 'style') keepSafeStyle(element, a.value);
                continue;
            }
            if (!keptAttributes.includes(a.name)) element.removeAttribute(a.name);
        }
    }
    function removeScriptURLs(element) {
        for (const key of ['href','src']) {
            const value = element.getAttribute(key) || '';
            if (/^\s*(javascript|vbscript|blob):/i.test(value)) element.removeAttribute(key);
        }
    }
    function sanitize(root) {
        root.querySelectorAll(removedElements).forEach(n => n.remove());
        root.querySelectorAll('*').forEach(n => {
            sanitizeAttributes(n);
            if (n.tagName === 'INPUT') { if (n.type !== 'checkbox') n.remove(); else n.disabled = true; }
            removeScriptURLs(n);
        });
    }
    function isInline(child) {
        return child.nodeType === 3 || (child.nodeType === 1 && /^(A|SPAN|STRONG|EM|B|I|U|S|CODE|IMG|BR|SMALL|SUP|SUB|MARK)$/.test(child.tagName));
    }
    function wrapInlineRuns(container) {
        let paragraph = null;
        for (const child of [...container.childNodes]) {
            if (!isInline(child)) { paragraph = null; continue; }
            if (!paragraph && child.nodeType === 3 && !child.textContent.trim()) continue;
            if (!paragraph) { paragraph = node('p'); child.before(paragraph); }
            paragraph.append(child);
        }
    }
    function wrapLooseProse(root) {
        for (const container of [...root.querySelectorAll('div,section,article,main,blockquote'), root]) {
            if (container.matches('.math-block,.mermaid')) continue;
            wrapInlineRuns(container);
        }
    }
    // A quotation mark inside a CSV text; returns how many of the following characters it also used up.
    function readQuote(reader, following) {
        if (reader.quoted && following === '"') { reader.value += '"'; return 1; }
        reader.quoted = !reader.quoted;
        return 0;
    }
    function readCharacter(reader, c, delimiter) {
        if (!reader.quoted && (c === delimiter || c === '\n')) {
            reader.row.push(reader.value); reader.value = '';
            if (c === '\n') { reader.rows.push(reader.row); reader.row = []; }
        } else if (c !== '\r' || reader.quoted) reader.value += c;
    }
    function csvRows(text, delimiter) {
        const reader = {rows: [], row: [], value: '', quoted: false};
        for (let i = 0; i < text.length; i++) {
            if (text[i] === '"') i += readQuote(reader, text[i + 1]);
            else readCharacter(reader, text[i], delimiter);
        }
        if (reader.value || reader.row.length) { reader.row.push(reader.value); reader.rows.push(reader.row); }
        if (reader.quoted) throw Error('A CSV field has an unclosed quotation mark.');
        return reader.rows;
    }
    function csv(text, delimiter) {
        const rows = csvRows(text, delimiter);
        const table = node('table', 'csv'), head = table.createTHead(), body = table.createTBody();
        rows.forEach((r, i) => { const tr = (i ? body : head).insertRow(); r.forEach(v => tr.append(node(i ? 'td' : 'th', '', v))); });
        return table.outerHTML;
    }
    // The simple `key: value` lines of a YAML front matter; nested values are not needed for a title page.
    // The block between two rules at the very top of a text, when it is front matter: a list of "key: value" lines, comments, list
    // items and indented continuations. A rule, some prose and another rule is a horizontal rule and a paragraph, not front matter.
    function splitFrontMatter(text) {
        const found = /^---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/.exec(text);
        if (!found) return null;
        const lines = found[1].split(/\r?\n/);
        if (!lines.some(line => /^[A-Za-z][\w-]*[ \t]*:/.test(line))) return null;
        if (lines.some(line => line.trim() && !/^([A-Za-z][\w-]*[ \t]*:|[ \t]+\S|-[ \t]|#)/.test(line))) return null;
        return {lines, length: found[0].length};
    }
    function frontMatter(text) {
        const block = splitFrontMatter(text), values = {};
        if (!block) return values;
        for (let i = 0; i < block.lines.length; i++) {
            const pair = /^([A-Za-z][\w-]*)[ \t]*:[ \t]*(.*)$/.exec(block.lines[i]);
            if (!pair) continue;
            let value = pair[2].trim();
            // A folded or literal scalar ("title: >-") continues on the indented lines below it.
            if (/^[>|][-+]?$/.test(value)) {
                const parts = [];
                while (i + 1 < block.lines.length && /^[ \t]+\S/.test(block.lines[i + 1])) parts.push(block.lines[++i].trim());
                value = parts.join(' ');
            }
            if (/^(["']).*\1$/.test(value)) value = value.slice(1, -1);
            const key = pair[1].toLowerCase();
            if (value && !(key in values)) values[key] = value;
        }
        return values;
    }
    const withoutFrontMatter = text => { const block = splitFrontMatter(text); return block ? text.slice(block.length) : text; };
    function pictureName(url) {
        if (/^data:/i.test(url)) return 'embedded picture';
        const last = url.split('?')[0].split('/').pop();
        try { return decodeURIComponent(last); } catch { return last; }
    }
    function longDate(value, locale) {
        const day = /^(\d{4})-(\d{2})-(\d{2})/.exec(value || '');
        const date = day ? new Date(Number(day[1]), Number(day[2]) - 1, Number(day[3])) : (value ? null : new Date());
        if (!date || isNaN(date)) return value || '';
        try { return date.toLocaleDateString(locale || undefined, {year: 'numeric', month: 'long', day: 'numeric'}); } catch { return date.toDateString(); }
    }

    Object.assign(window.MVBook, {sanitizeBookHTML, sanitize, wrapLooseProse, csv, frontMatter, withoutFrontMatter, pictureName, longDate});
})();
