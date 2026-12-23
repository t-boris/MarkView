/* Book layout: text, lists and tables laid onto pages. */
(() => {
    'use strict';
    const {source, state, isDocument, node, page, nextPage, fits, withoutIDs, splitAt, prefixThatFits, breakable, withoutWidows} = window.MVBook;

    const wrapperTags = ['DIV','SECTION','ARTICLE','MAIN','HEADER','FOOTER'];
    // A container that only groups other blocks: its children are laid out one by one.
    function isWrapper(element) {
        return wrapperTags.includes(element.tagName) && !['chapter-header', 'mermaid', 'math-block'].some(name => element.classList.contains(name));
    }
    async function flowChildren(element, inherited) {
        const children = [...element.childNodes].filter(x => x.nodeType === 1 || x.textContent.trim());
        const ids = [...inherited, ...(element.id ? [element.id] : [])];
        for (let index=0; index<children.length; index++) await flow(children[index], index === 0 ? ids : []);
    }
    async function flow(element, inherited = []) {
        if (element.nodeType === Node.TEXT_NODE) {
            if (!element.textContent.trim()) return;
            element = node('p', '', element.textContent);
        }
        if (element.nodeType !== Node.ELEMENT_NODE) return;
        if (isWrapper(element)) { await flowChildren(element, inherited); return; }
        if (inherited.length) { element = element.cloneNode(true); element.dataset.aliasIds = JSON.stringify(inherited); }
        if (element.tagName === 'TABLE') { await flowTable(element); return; }
        if (element.tagName === 'UL' || element.tagName === 'OL') { await flowList(element); return; }
        await flowBlock(element);
    }
    // Where to break a block that does not fit; 0 when it has to start again on a new page.
    function splitOffset(block) {
        const occupied = () => state.current.childNodes.length;
        let at = prefixThatFits(block, state.current);
        if (at <= 0 || at >= block.textContent.length) {
            if (occupied()) return 0;
            throw Error('A block cannot fit on a page without clipping. Try a landscape page or simplify an oversized formula/image.');
        }
        if (isDocument() && occupied()) {
            // Never leave a single line of a paragraph at the foot of a page or at the head of the next one.
            const adjusted = withoutWidows(block, at);
            if (adjusted <= 0) return 0;
            at = adjusted;
        }
        return at;
    }
    // Starts a new page for a block that did not fit; returns what of the block is still to be laid out.
    async function continueBlock(block, total) {
        const oversized = total > state.bodyHeight;
        // Move an ordinary block intact before considering a split. Long paragraphs/code
        // still split at real text boundaries, preserving markup and all characters.
        // A document also splits a long block that would leave a large gap, when enough of it fits (see breakable).
        if (state.current.childNodes.length && !oversized && !breakable(block, total)) { await nextPage(); return block; }
        const at = splitOffset(block);
        if (!at) { await nextPage(); return block; }
        const [first, rest] = splitAt(block, at);
        state.current.append(first); rest.classList.add('continuation'); await nextPage();
        return rest;
    }
    async function flowBlock(element) {
        let remaining = element.cloneNode(true);
        while (remaining) {
            state.current.append(remaining);
            if (fits()) return;
            const total = remaining.getBoundingClientRect().height;
            remaining.remove();
            remaining = await continueBlock(remaining, total);
        }
    }
    // A copy of the list, without its items, at the end of the current page.
    function openList(cursor) {
        cursor.fragment = cursor.list.cloneNode(false);
        state.current.append(cursor.fragment);
    }
    // The same, numbered from the item it is about to take.
    function openNumberedList(cursor) {
        openList(cursor);
        if (cursor.list.tagName === 'OL') cursor.fragment.start = cursor.count;
    }
    // An item taller than a whole page: what fits stays, the rest goes on in the list on the next page.
    async function splitListItem(cursor, item) {
        const at = prefixThatFits(item, cursor.fragment, () => fits());
        if (!at || at >= item.textContent.length) throw Error('An oversized list item cannot be laid out without clipping.');
        const [first, rest] = splitAt(item, at); cursor.fragment.append(first);
        rest.classList.add('continuation'); await nextPage(); openList(cursor);
        return rest;
    }
    async function flowListItem(cursor, remaining) {
        for (;;) {
            cursor.fragment.append(remaining);
            if (fits()) return;
            remaining.remove();
            if (cursor.fragment.children.length || state.current.children.length > 1) {
                if (!cursor.fragment.children.length) cursor.fragment.remove();
                await nextPage(); openNumberedList(cursor); continue;
            }
            remaining = await splitListItem(cursor, remaining);
        }
    }
    async function flowList(list) {
        const cursor = {list, count: Number(list.getAttribute('start') || 1), fragment: null};
        for (const item of [...list.children]) {
            if (!cursor.fragment || cursor.fragment.parentElement !== state.current) openNumberedList(cursor);
            await flowListItem(cursor, item.cloneNode(true));
            cursor.count++;
        }
    }
    function flowMergedTable(table) {
        const test = table.cloneNode(true); state.current.append(test);
        if (fits()) return;
        test.remove(); if (state.current.children.length) page(); state.current.append(test);
        if (!fits()) throw Error('A table with merged rows is taller than a page. Split it at the source or choose a larger page.');
    }
    // A table that fits the rest of the page stays whole, and so does a small one that moves to the next page.
    async function keptWhole(table) {
        const probe = table.cloneNode(true); state.current.append(probe);
        const whole = probe.getBoundingClientRect().height, room = fits(); probe.remove();
        if (!room && !(whole <= state.bodyHeight * 0.45 && state.current.children.length)) return false;
        if (!room) await nextPage();
        state.current.append(table.cloneNode(true));
        return true;
    }
    // The next part of a table on the current page, with its head repeated.
    function startTable(sheet) {
        sheet.fragment = sheet.table.cloneNode(false);
        for (const x of sheet.table.children) if (['THEAD','COLGROUP','CAPTION'].includes(x.tagName)) sheet.fragment.append(withoutIDs(x.cloneNode(true)));
        sheet.body = sheet.fragment.createTBody(); state.current.append(sheet.fragment);
    }
    const hasContent = part => !!part.textContent.trim() || !!part.querySelector('img,svg');
    // The content of a cell cut where the given height ends, measured in a hidden box of the cell's width.
    function cellHalves(measured, available) {
        const probe = node('div'); probe.style.cssText = `position:absolute;left:-10000px;width:${measured.w}px;font-size:9.5px;line-height:1.5`;
        source.append(probe); const candidate = node('div'); candidate.innerHTML = measured.html;
        probe.append(candidate);
        let halves;
        if (probe.getBoundingClientRect().height <= available) halves = [candidate, node('div')];
        else {
            candidate.remove(); const at = prefixThatFits(candidate, probe, () => probe.getBoundingClientRect().height <= available);
            if (!at) { probe.remove(); throw Error('A table cell contains an unbreakable object taller than the page.'); }
            halves = splitAt(candidate, at);
        }
        return {probe, halves};
    }
    function splitCell(cell, measured, available) {
        const {probe, halves: [a, b]} = cellHalves(measured, available);
        const first = cell.cloneNode(false), rest = withoutIDs(cell.cloneNode(false)); first.innerHTML = a.innerHTML; rest.innerHTML = b.innerHTML;
        const result = {first, rest, progressed: hasContent(a), hasRest: hasContent(b)};
        probe.remove();
        return result;
    }
    // One exceptionally long row: split EACH cell at a line boundary and preserve
    // the column grid across continuation rows, rather than cropping the table.
    // Returns the row that continues on the next page, or null when nothing is left.
    function splitRow(sheet, row) {
        sheet.body.append(row);
        const measurements = [...row.cells].map(cell => ({w:cell.getBoundingClientRect().width - 17, html:cell.innerHTML}));
        row.remove();
        const available = state.bodyHeight - sheet.fragment.getBoundingClientRect().height - 38;
        const first = row.cloneNode(false), rest = withoutIDs(row.cloneNode(false)); let progressed = false, hasRest = false;
        [...row.cells].forEach((cell, i) => {
            const part = splitCell(cell, measurements[i], available);
            progressed ||= part.progressed; hasRest ||= part.hasRest;
            first.append(part.first); rest.append(part.rest);
        });
        if (!progressed) throw Error('A table row could not be split safely.');
        sheet.body.append(first);
        if (!fits()) throw Error('A split table row still exceeds the page. Try landscape pages.');
        return hasRest ? rest : null;
    }
    async function flowRow(sheet, row) {
        while (row) {
            sheet.body.append(row);
            if (fits()) return;
            row.remove();
            if (sheet.body.children.length || state.current.children.length > 1) {
                if (!sheet.body.children.length) sheet.fragment.remove();
                await nextPage(); startTable(sheet); continue;
            }
            row = splitRow(sheet, row);
            if (row) { await nextPage(); startTable(sheet); }
        }
    }
    async function flowTable(table) {
        if (table.querySelector('[rowspan]:not([rowspan="1"])')) { flowMergedTable(table); return; }
        if (isDocument() && await keptWhole(table)) return;
        const sheet = {table, fragment: null, body: null};
        startTable(sheet);
        const rows = [...table.querySelectorAll(':scope > tbody > tr, :scope > tfoot > tr, :scope > tr')];
        for (const original of rows) await flowRow(sheet, original.cloneNode(true));
    }

    Object.assign(window.MVBook, {flow});
})();
