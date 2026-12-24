/* Book layout: where a block may break between two pages. */
(() => {
    'use strict';
    const {source, state, isDocument, fits, withoutIDs} = window.MVBook;

    function splitAt(element, offset) {
        const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT); let t, remaining = offset;
        while ((t = walker.nextNode())) {
            if (remaining <= t.length) {
                const first = document.createRange(); first.selectNodeContents(element); first.setEnd(t, remaining);
                const rest = document.createRange(); rest.selectNodeContents(element); rest.setStart(t, remaining);
                const a = element.cloneNode(false), b = withoutIDs(element.cloneNode(false));
                a.append(first.cloneContents()); b.append(rest.cloneContents());
                b.querySelectorAll('[id]').forEach(x => { if (a.querySelector('#' + CSS.escape(x.id))) x.removeAttribute('id'); });
                return [a, b];
            }
            remaining -= t.length;
        }
        return [element.cloneNode(true), element.cloneNode(false)];
    }
    function boundaries(text) {
        const out = [0];
        // Word boundaries for prose; per-character boundaries for CJK/very long identifiers.
        const regex = /\S+\s*|\s+/gu; let m;
        while ((m = regex.exec(text))) {
            if (m[0].length > 80) {
                let at = m.index;
                for (const c of m[0]) { at += c.length; out.push(at); }
            } else out.push(m.index + m[0].length);
        }
        return out;
    }
    // The offsets after each line break: a printed program breaks between its lines, not inside one.
    function lineBoundaries(text) {
        const out = [0];
        for (let i = 0; i < text.length; i++) if (text[i] === '\n' && i + 1 < text.length) out.push(i + 1);
        out.push(text.length);
        return out;
    }
    function prefixThatFits(element, container, test = () => fits(container)) {
        const search = points => {
            let lo = 0, hi = points.length - 1;
            while (lo < hi) {
                const mid = Math.ceil((lo + hi) / 2), candidate = splitAt(element, points[mid])[0];
                container.append(candidate); const good = test(); candidate.remove();
                if (good) lo = mid; else hi = mid - 1;
            }
            return points[lo];
        };
        const text = element.textContent;
        // Only when a single line is taller than the room does the block break inside a line.
        const byLine = isDocument() && element.tagName === 'PRE' ? search(lineBoundaries(text)) : 0;
        return byLine > 0 ? byLine : search(boundaries(text));
    }

    // A heading, and in a document also a line that introduces what follows ("as in this picture:") and the rule above footnotes.
    function keepsWithNext(el) {
        if (el.nodeType !== 1) return false;
        if (/^H[1-6]$/.test(el.tagName) || el.classList.contains('chapter-header')) return true;
        if (!isDocument()) return false;
        // A lead-in line ends with a colon, or is a bold or italic line on its own (the caption of a table: "**Table 1.2 — Decisions**").
        const leadIn = el.tagName === 'P' && el.textContent.length < 240 && (/[:：]\s*$/.test(el.textContent) || captionLine(el));
        return leadIn || (el.tagName === 'HR' && el.classList.contains('footnotes-sep'));
    }
    function captionLine(el) {
        const parts = [...el.childNodes].filter(x => x.nodeType === 1 || x.textContent.trim());
        return parts.length === 1 && parts[0].nodeType === 1 && ['STRONG', 'B', 'EM', 'I'].includes(parts[0].tagName);
    }
    // In a document a long paragraph, quotation or code block is split instead of moved whole when at least four lines of it fit.
    function breakable(element, total) {
        if (!isDocument() || !['P', 'BLOCKQUOTE', 'PRE'].includes(element.tagName) || total < state.bodyHeight * 0.2) return false;
        // The page body has a fixed height, so the room is measured from the bottom of what is already on the page.
        const last = state.current.lastElementChild;
        const used = last ? last.getBoundingClientRect().bottom - state.current.getBoundingClientRect().top : 0;
        return state.bodyHeight - used >= 4 * lineHeightOf(element);
    }
    function lineHeightOf(element) {
        state.current.append(element);
        const value = parseFloat(getComputedStyle(element).lineHeight);
        element.remove();
        return isNaN(value) ? 16 : value;
    }
    function heightOf(element) {
        const probe = element.cloneNode(true); source.append(probe);
        const value = probe.getBoundingClientRect().height; probe.remove();
        return value;
    }
    // The split offset moved back so that the rest keeps at least two lines; 0 when the first part would have fewer than two.
    function withoutWidows(element, at) {
        const lineHeight = lineHeightOf(element), pad = element.tagName === 'P' ? 1 : 14;
        const text = element.textContent, points = element.tagName === 'PRE' ? lineBoundaries(text) : boundaries(text);
        let index = points.indexOf(at);
        if (index < 0) return at;
        for (let guard = 0; guard < 60; guard++) {
            const [first, rest] = splitAt(element, points[index]);
            if (heightOf(first) < 2 * lineHeight + pad) return 0;
            if (heightOf(rest) >= 2 * lineHeight + pad) return points[index];
            index -= element.tagName === 'PRE' ? 1 : 8;
            if (index <= 0) return 0;
        }
        return 0;
    }

    Object.assign(window.MVBook, {splitAt, prefixThatFits, keepsWithNext, breakable, withoutWidows});
})();
