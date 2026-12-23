/* Book-specific layout. Every emitted PDF page is an already typeset page, never a slice
   through a long document. Native code builds destinations/annotations from these coordinates.
   This first script holds the state and the page helpers the other markview-book-*.js scripts share. */
(() => {
    'use strict';
    const source = document.getElementById('source'), pages = document.getElementById('pages');
    const state = {
        chapters: [], options: {}, width: 595, height: 842, bodyHeight: 704,
        current: null, currentTitle: '', warnings: [], aliases: new Map(),
        // A single file printed as a document: title page from its front matter, no chapter heading, contents only when long.
        documentMeta: {title: '', subtitle: '', author: '', date: ''}
    };
    const isDocument = () => state.options.mode === 'document';
    const escapeHtml = window.mvKit.escapeHtml;
    const slug = text => text.toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, '').replace(/ /g, '-');
    const node = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };
    const canonical = value => { const u = new URL(value); u.hash = ''; u.search = ''; return decodeURIComponent(u.href); };
    // Lets the page process its other messages (a cancellation, for one) between two pages. It is a message-channel task and not a
    // timer: WebKit aligns the timers of a page that is not on screen, as this one never is, to a second and then to longer intervals,
    // which turned a document of several hundred pages into minutes of waiting.
    const yieldLayout = (() => {
        const channel = new MessageChannel(), waiting = [];
        channel.port1.onmessage = () => waiting.shift()();
        return () => new Promise(resolve => { waiting.push(resolve); channel.port2.postMessage(0); });
    })();
    const aliasKey = (url, anchor = '') => canonical(url) + '#' + anchor;
    function page(title = state.currentTitle, cls = '') {
        if (pages.children.length >= 2000) throw Error('This book exceeds 2,000 pages. Choose fewer sources; no pages were truncated.');
        const p = node('section', 'page ' + cls);
        const head = node('div', 'running-head'); head.append(node('span', '', state.options.title), node('span', '', title));
        const content = node('div', 'page-content');
        const foot = node('div', 'running-foot'); foot.append(node('span', '', isDocument() ? (state.documentMeta.author || state.documentMeta.date) : (state.options.author || state.options.title)), node('span', 'page-number'));
        p.append(head, content, foot); pages.append(p); state.current = content;
        return p;
    }
    function fits(container = state.current) { return container.scrollHeight <= state.bodyHeight + 0.5; }
    function withoutIDs(n) { if (n.nodeType === 1) { n.removeAttribute('id'); n.querySelectorAll('[id]').forEach(x => x.removeAttribute('id')); } return n; }
    // Starts a page and lets the page process its messages before the layout goes on.
    async function nextPage() { page(); await yieldLayout(); }

    window.MVBook = {source, pages, state, isDocument, escapeHtml, slug, node, canonical, yieldLayout, aliasKey, page, nextPage, fits, withoutIDs};
})();
