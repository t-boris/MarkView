(function () {
    'use strict';
    const thread = document.getElementById('thread');
    let turns = [], live = null, pending = null;
    const T = window.MarkViewThemes;

    // Every message goes through mvBridge.send (mv-kit.js), which checks it against bridge-contract.json (AR-28).
    function post(type, payload) { window.mvBridge.send(type, payload, 'discussion'); }
    const esc = window.mvKit.escapeHtml;
    const VISUAL = ['mermaid', 'svg', 'chart', 'html', 'slides', 'presentation', 'image'];
    const deckState = new Map();
    const copySources = new Map();

    function sanitizeDiscussionHTML(rawHTML) {
        return window.mvKit.sanitizeHtml(rawHTML, 'discussion');
    }

    function sanitizeMermaidSVG(rawSVG) {
        return window.mvKit.sanitizeMermaidSvg(rawSVG);
    }

    // Event handlers, scripts in values and anything that loads from outside the drawing.
    function isActiveAttribute(attr) {
        const name = attr.name.toLowerCase(), value = attr.value.trim().toLowerCase();
        const link = name === 'href' || name === 'xlink:href';
        if (name.startsWith('on') || value.startsWith('javascript:')) return true;
        return (link && !value.startsWith('#')) || /url\(\s*['"]?(?!#)/.test(value);
    }

    function removeActiveAttributes(node) {
        for (const attr of [...node.attributes]) {
            if (isActiveAttribute(attr)) node.removeAttribute(attr.name);
        }
    }

    // ---- SVG: parsed, stripped of anything active, serialized back ----
    function cleanSVG(source) {
        const doc = new DOMParser().parseFromString(source, 'image/svg+xml');
        const root = doc.documentElement;
        if (!root || root.nodeName.toLowerCase() !== 'svg' || doc.querySelector('parsererror')) return null;
        root.querySelectorAll('script, foreignObject, iframe, object, embed, audio, video, animate, set').forEach((n) => n.remove());
        const all = [root, ...root.querySelectorAll('*')];
        for (const node of all) removeActiveAttributes(node);
        root.removeAttribute('width'); root.removeAttribute('height');
        if (!root.getAttribute('viewBox')) root.setAttribute('viewBox', '0 0 800 500');
        return new XMLSerializer().serializeToString(root);
    }

    // ---- Markdown ----
    const md = window.markdownit({ html: false, linkify: true, breaks: false });
    // Only addresses written as such become links: a bare `README.md` is a file, not a site in the .md domain.
    md.linkify.set({ fuzzyLink: false });
    const defaultFence = md.renderer.rules.fence;
    md.renderer.rules.fence = function (tokens, idx, options, env, self) {
        const token = tokens[idx];
        const lang = (token.info || '').trim().split(/\s+/)[0].toLowerCase();
        const src = token.content;
        const tools = (label) => '<div class="tools">' + (label === 'Save PNG' ? '' : '<button data-expand>Expand</button> ') + '<button data-save>' + label + '</button></div>';
        if (lang === 'mermaid') return '<figure class="visual" data-kind="mermaid" data-src="' + encodeURIComponent(src) + '">' + tools('Save SVG') + '<div class="body"></div></figure>';
        if (lang === 'svg') {
            const svg = cleanSVG(src);
            return svg ? '<figure class="visual" data-kind="svg">' + tools('Save SVG') + svg + '</figure>'
                       : '<p class="drawing error">The drawing could not be read.</p>';
        }
        if (lang === 'chart') return '<figure class="visual" data-kind="chart" data-src="' + encodeURIComponent(src) + '">' + tools('Save PNG') + '<canvas></canvas></figure>';
        if (lang === 'html') {
            return '<figure class="visual" data-kind="html" data-src="' + encodeURIComponent(src) + '"></figure>';
        }
        if (lang === 'slides' || lang === 'presentation') {
            return '<figure class="visual deck-figure" data-kind="slides" data-src="' + encodeURIComponent(src) + '"></figure>';
        }
        if (lang === 'image') {
            return '<figure class="visual image-figure" data-kind="image" data-src="' + encodeURIComponent(src) + '"></figure>';
        }
        return defaultFence(tokens, idx, options, env, self);
    };
    md.renderer.rules.link_open = function (tokens, idx, options, env, self) {
        tokens[idx].attrSet('target', '_blank');
        return self.renderToken(tokens, idx, options);
    };

    // The notes block at the end is for the app, not for the reader.
    function visibleText(text, streaming) {
        let out = text;
        const notes = out.indexOf('```discussion-notes');
        if (notes >= 0) out = out.slice(0, notes);
        let drawing = false;
        let drawingKind = '';
        if (streaming) {
            const fences = [...out.matchAll(/^```/gm)];
            if (fences.length % 2 === 1) {
                const at = fences[fences.length - 1].index;
                const lang = (out.slice(at + 3).split('\n')[0] || '').trim().toLowerCase();
                if (VISUAL.includes(lang)) { out = out.slice(0, at); drawing = true; drawingKind = lang; }
            }
        }
        return { text: out.trim(), drawing, drawingKind };
    }

    // ---- Hydration of diagrams, charts, images, and inline slide decks ----
    const mermaidCache = new Map();
    let counter = 0;
    function themeMermaid() { try { mermaid.initialize(Object.assign({ startOnLoad: false, securityLevel: 'strict' }, T.mermaid())); } catch (e) {} }

    function renderChartOnCanvas(canvas, rawConfig) {
        const config = typeof rawConfig === 'string' ? JSON.parse(rawConfig) : Object.assign({}, rawConfig);
        config.options = Object.assign({ animation: false, responsive: true, maintainAspectRatio: true }, config.options || {});
        const current = T.current(), palette = T.chartPalette(current.id, current.override);
        const pie = ['pie', 'doughnut', 'polarArea'].includes(config.type);
        ((config.data || {}).datasets || []).forEach((ds, i) => {
            if (!ds.backgroundColor) ds.backgroundColor = pie ? palette : palette[i % palette.length];
            if (!ds.borderColor && !pie && ['line', 'radar'].includes(config.type)) ds.borderColor = palette[i % palette.length];
        });
        Chart.defaults.color = T.token('--chart-text');
        Chart.defaults.borderColor = T.token('--chart-grid');
        new Chart(canvas, config);
    }

    function renderMermaidInto(container, src) {
        const key = T.signature() + ':' + src;
        if (mermaidCache.has(key)) { container.innerHTML = sanitizeMermaidSVG(mermaidCache.get(key)); return; }
        container.innerHTML = '<span class="drawing">Drawing…</span>';
        mermaid.render('mmd' + (++counter), src).then((r) => {
            const clean = sanitizeMermaidSVG(r.svg);
            mermaidCache.set(key, clean);
            container.innerHTML = clean;
        }).catch(() => {
            container.innerHTML = '<pre><code>' + esc(src) + '</code></pre><p class="drawing error">This diagram could not be drawn; its source is shown.</p>';
        });
    }

    function buildDeckExportHTML(deck) {
        const slides = (deck.slides || []).map((s, i) => {
            const pts = (s.bullets || s.paragraphs || []).map((p) => '<li>' + esc(String(p)) + '</li>').join('');
            let vis = '';
            if (s.visual && s.visual.kind === 'svg') {
                const svg = cleanSVG(String(s.visual.content || s.visual.markup || ''));
                if (svg) vis = '<div class="vis">' + svg + '</div>';
            }
            return '<section class="slide"><div class="kicker">' + esc(s.kicker || ('Slide ' + (i + 1))) + '</div><h2>' + esc(s.title || '') + '</h2>' + (pts ? '<ul>' + pts + '</ul>' : '') + vis + '</section>';
        }).join('\n');
        return '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>' + esc(deck.title || 'Presentation') +
            '</title><style>body{font:15px/1.5 -apple-system,system-ui,sans-serif;margin:0;padding:24px;background:#0f1419;color:#e6edf3}' +
            '.slide{max-width:920px;margin:0 auto 24px;padding:24px;border-radius:12px;background:#161b22;border:1px solid #30363d}' +
            '.kicker{font-size:11px;letter-spacing:.08em;text-transform:uppercase;color:#58a6ff;margin-bottom:6px}' +
            'h2{margin:0 0 12px}.vis svg{max-width:100%;height:auto;display:block;margin:14px auto 0}</style></head><body><h1>' +
            esc(deck.title || 'Presentation') + '</h1>' + slides + '</body></html>';
    }

    function renderDeckInto(host, deck, deckKey, isFullscreen) {
        const slides = Array.isArray(deck.slides) ? deck.slides.filter((s) => s && (s.title || s.bullets || s.paragraphs)) : [];
        if (!slides.length) {
            host.innerHTML = '<p class="drawing error">This presentation has no readable slides.</p>';
            return;
        }
        const rawIndex = deckState.get(deckKey) || 0;
        const index = Math.max(0, Math.min(rawIndex, slides.length - 1));
        deckState.set(deckKey, index);
        const slide = slides[index];

        host.replaceChildren();
        const bar = document.createElement('div');
        bar.className = 'deck-bar';
        const titleEl = document.createElement('div');
        titleEl.className = 'deck-title';
        titleEl.textContent = deck.title || 'Presentation';
        const actions = document.createElement('div');
        actions.className = 'deck-actions';
        const countEl = document.createElement('span');
        countEl.className = 'deck-count';
        countEl.textContent = 'Slide ' + (index + 1) + ' / ' + slides.length;
        actions.appendChild(countEl);
        if (isFullscreen) {
            const closeBtn = document.createElement('button');
            closeBtn.textContent = 'Close';
            closeBtn.addEventListener('click', () => host.dispatchEvent(new CustomEvent('deck-close')));
            actions.appendChild(closeBtn);
        } else {
            const presentBtn = document.createElement('button');
            presentBtn.textContent = 'Present';
            presentBtn.addEventListener('click', () => openDeckViewer(deck, deckKey));
            const saveBtn = document.createElement('button');
            saveBtn.textContent = 'Save HTML';
            saveBtn.addEventListener('click', () => {
                post('save', { name: 'presentation.html', base64: false, data: buildDeckExportHTML(deck) });
            });
            actions.append(presentBtn, saveBtn);
        }
        bar.append(titleEl, actions);

        const hasVisual = Boolean(slide.visual && slide.visual.kind && slide.visual.kind !== 'none');
        const stage = document.createElement('div');
        stage.className = 'deck-stage' + (hasVisual ? '' : ' text-only');
        const textCol = document.createElement('div');
        if (slide.kicker) {
            const kicker = document.createElement('div');
            kicker.className = 'deck-kicker';
            kicker.textContent = String(slide.kicker);
            textCol.appendChild(kicker);
        }
        const heading = document.createElement('h3');
        heading.className = 'deck-slide-title';
        heading.textContent = String(slide.title || '');
        textCol.appendChild(heading);
        const lines = Array.isArray(slide.bullets) ? slide.bullets : (Array.isArray(slide.paragraphs) ? slide.paragraphs : []);
        if (lines.length) {
            const list = document.createElement('ul');
            list.className = 'deck-bullets';
            for (const line of lines) {
                const li = document.createElement('li');
                li.textContent = String(line);
                list.appendChild(li);
            }
            textCol.appendChild(list);
        }
        stage.appendChild(textCol);

        if (hasVisual) {
            const visBox = document.createElement('div');
            visBox.className = 'deck-visual';
            const kind = String(slide.visual.kind || '').toLowerCase();
            const content = slide.visual.content || slide.visual.markup || '';
            if (kind === 'svg') {
                const svg = cleanSVG(String(content));
                if (svg) visBox.innerHTML = sanitizeDiscussionHTML(svg);
                else visBox.innerHTML = '<span class="drawing error">Diagram could not be read.</span>';
            } else if (kind === 'mermaid') {
                const body = document.createElement('div');
                body.style.width = '100%';
                visBox.appendChild(body);
                renderMermaidInto(body, String(content));
            } else if (kind === 'chart') {
                const canvas = document.createElement('canvas');
                visBox.appendChild(canvas);
                try { renderChartOnCanvas(canvas, content); }
                catch (e) { visBox.innerHTML = '<span class="drawing error">Chart could not be drawn.</span>'; }
            } else if (kind === 'image' && /^data:image\/(?:png|jpe?g|gif|webp|avif);base64,/i.test(String(slide.visual.dataUrl || ''))) {
                const img = document.createElement('img');
                img.className = 'generated-img';
                img.src = slide.visual.dataUrl;
                img.alt = String(slide.visual.caption || slide.title || '');
                visBox.appendChild(img);
            }
            if (slide.visual.caption) {
                const cap = document.createElement('div');
                cap.className = 'deck-visual-caption';
                cap.textContent = String(slide.visual.caption);
                visBox.appendChild(cap);
            }
            stage.appendChild(visBox);
        }

        const nav = document.createElement('div');
        nav.className = 'deck-nav';
        const prevBtn = document.createElement('button');
        prevBtn.textContent = '‹ Prev';
        prevBtn.disabled = index <= 0;
        prevBtn.addEventListener('click', () => { deckState.set(deckKey, Math.max(0, index - 1)); renderDeckInto(host, deck, deckKey, isFullscreen); });
        const dots = document.createElement('div');
        dots.className = 'deck-dots';
        slides.forEach((_, i) => {
            const dot = document.createElement('button');
            dot.className = 'deck-dot' + (i === index ? ' active' : '');
            dot.title = 'Slide ' + (i + 1);
            dot.addEventListener('click', () => { deckState.set(deckKey, i); renderDeckInto(host, deck, deckKey, isFullscreen); });
            dots.appendChild(dot);
        });
        const nextBtn = document.createElement('button');
        nextBtn.textContent = 'Next ›';
        nextBtn.disabled = index >= slides.length - 1;
        nextBtn.addEventListener('click', () => { deckState.set(deckKey, Math.min(slides.length - 1, index + 1)); renderDeckInto(host, deck, deckKey, isFullscreen); });
        nav.append(prevBtn, dots, nextBtn);

        host.append(bar, stage, nav);
    }

    function openDeckViewer(deck, deckKey) {
        const overlay = document.createElement('div');
        overlay.className = 'deck-overlay';
        const close = () => {
            overlay.remove();
            document.removeEventListener('keydown', onKey, true);
            render();
        };
        const onKey = (e) => {
            const slides = Array.isArray(deck.slides) ? deck.slides : [];
            const cur = deckState.get(deckKey) || 0;
            if (e.key === 'Escape') { e.preventDefault(); close(); }
            else if (e.key === 'ArrowRight' || e.key === ' ') {
                e.preventDefault();
                deckState.set(deckKey, Math.min(slides.length - 1, cur + 1));
                renderDeckInto(overlay, deck, deckKey, true);
            } else if (e.key === 'ArrowLeft') {
                e.preventDefault();
                deckState.set(deckKey, Math.max(0, cur - 1));
                renderDeckInto(overlay, deck, deckKey, true);
            }
        };
        overlay.addEventListener('deck-close', close);
        document.addEventListener('keydown', onKey, true);
        document.body.appendChild(overlay);
        renderDeckInto(overlay, deck, deckKey, true);
    }

    function hydrate(root) {
        root.querySelectorAll('figure[data-kind="html"]').forEach((fig) => {
            const src = decodeURIComponent(fig.dataset.src || '');
            const page = '<!DOCTYPE html><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; style-src \'unsafe-inline\'; img-src data:"><meta charset="utf-8"><style>body{font:14px/1.5 -apple-system,system-ui,sans-serif;margin:12px;color:#1f2328}</style>' + src;
            const frame = document.createElement('iframe');
            frame.setAttribute('sandbox', '');
            frame.srcdoc = page;
            fig.replaceChildren(frame);
        });
        root.querySelectorAll('figure[data-kind="mermaid"]').forEach((fig) => {
            renderMermaidInto(fig.querySelector('.body'), decodeURIComponent(fig.dataset.src));
        });
        root.querySelectorAll('figure[data-kind="chart"]').forEach((fig) => {
            try {
                renderChartOnCanvas(fig.querySelector('canvas'), decodeURIComponent(fig.dataset.src));
            } catch (e) {
                fig.innerHTML = '<p class="drawing error">This chart could not be drawn.</p>';
            }
        });
        root.querySelectorAll('figure[data-kind="slides"]').forEach((fig, idx) => {
            try {
                const raw = decodeURIComponent(fig.dataset.src || '');
                const deck = JSON.parse(raw);
                const key = (deck.title || 'deck') + ':' + raw.length + ':' + idx;
                renderDeckInto(fig, deck, key, false);
            } catch (e) {
                fig.innerHTML = '<p class="drawing error">This presentation could not be read.</p>';
            }
        });
        root.querySelectorAll('figure[data-kind="image"]').forEach((fig) => {
            try {
                const info = JSON.parse(decodeURIComponent(fig.dataset.src || ''));
                fig.replaceChildren();
                const dataUrl = String(info.dataUrl || '');
                if (/^data:image\/(?:png|jpe?g|gif|webp|avif);base64,/i.test(dataUrl)) {
                    const tools = document.createElement('div');
                    tools.className = 'tools';
                    const expandBtn = document.createElement('button');
                    expandBtn.setAttribute('data-expand', '');
                    expandBtn.textContent = 'Expand';
                    const saveBtn = document.createElement('button');
                    saveBtn.setAttribute('data-save', '');
                    saveBtn.textContent = 'Save PNG';
                    tools.append(expandBtn, document.createTextNode(' '), saveBtn);
                    const img = document.createElement('img');
                    img.className = 'generated-img';
                    img.src = dataUrl;
                    img.alt = String(info.caption || info.prompt || 'Illustration');
                    fig.append(tools, img);
                    if (info.caption) {
                        const cap = document.createElement('figcaption');
                        cap.textContent = String(info.caption);
                        fig.appendChild(cap);
                    }
                } else {
                    const note = document.createElement('p');
                    note.className = 'drawing';
                    note.textContent = info.caption ? ('Illustration: ' + info.caption) : (info.prompt || 'Illustration unavailable');
                    fig.appendChild(note);
                }
            } catch (e) {
                fig.innerHTML = '<p class="drawing error">This illustration could not be read.</p>';
            }
        });
    }

    // ---- Full-window viewer of a drawing or image: wheel zooms, drag pans, Esc closes ----
    function openViewer(media) {
        const isImg = media.tagName.toLowerCase() === 'img';
        let w, h, copy;
        if (isImg) {
            w = media.naturalWidth || media.getBoundingClientRect().width || 800;
            h = media.naturalHeight || media.getBoundingClientRect().height || 600;
            copy = media.cloneNode(true);
            copy.removeAttribute('style');
            copy.className = '';
            copy.style.cssText = 'display:block;max-width:none;max-height:none;width:' + w + 'px;height:' + h + 'px;';
        } else {
            const box = media.viewBox && media.viewBox.baseVal;
            w = (box && box.width) || media.getBoundingClientRect().width || 800;
            h = (box && box.height) || media.getBoundingClientRect().height || 600;
            copy = media.cloneNode(true);
            copy.removeAttribute('style');
            copy.setAttribute('width', w); copy.setAttribute('height', h);
            copy.style.cssText = 'display:block;max-width:none;max-height:none;';
        }
        const overlay = document.createElement('div');
        overlay.id = 'viewer';
        overlay.innerHTML = '<div class="vbar"><button data-v="in">+</button><button data-v="out">&minus;</button><button data-v="fit">Fit</button><button data-v="one">100%</button><button data-v="close">Close</button></div><div class="vstage"></div>';
        const stage = overlay.querySelector('.vstage');
        stage.appendChild(copy);
        document.body.appendChild(overlay);
        let k = 1, x = 0, y = 0;
        const apply = () => { copy.style.transform = 'translate(' + x + 'px,' + y + 'px) scale(' + k + ')'; };
        copy.style.transformOrigin = '0 0';
        const fit = () => {
            const r = stage.getBoundingClientRect();
            k = Math.min(r.width / w, r.height / h) * 0.96;
            x = (r.width - w * k) / 2; y = (r.height - h * k) / 2; apply();
        };
        const zoomAt = (factor, cx, cy) => {
            const nk = Math.min(Math.max(k * factor, 0.05), 20);
            x = cx - (cx - x) * (nk / k); y = cy - (cy - y) * (nk / k); k = nk; apply();
        };
        const center = () => { const r = stage.getBoundingClientRect(); return [r.width / 2, r.height / 2]; };
        const close = () => { overlay.remove(); document.removeEventListener('keydown', onKey, true); };
        const onKey = (e) => { if (e.key === 'Escape') { e.preventDefault(); close(); } };
        document.addEventListener('keydown', onKey, true);
        stage.addEventListener('wheel', (e) => {
            e.preventDefault();
            const r = stage.getBoundingClientRect();
            zoomAt(Math.exp(-e.deltaY * 0.0025), e.clientX - r.left, e.clientY - r.top);
        }, { passive: false });
        let drag = null;
        stage.addEventListener('mousedown', (e) => { drag = { x: e.clientX - x, y: e.clientY - y }; stage.classList.add('grab'); });
        window.addEventListener('mousemove', (e) => { if (drag) { x = e.clientX - drag.x; y = e.clientY - drag.y; apply(); } });
        window.addEventListener('mouseup', () => { drag = null; stage.classList.remove('grab'); });
        stage.addEventListener('dblclick', fit);
        overlay.querySelector('.vbar').addEventListener('click', (e) => {
            const a = e.target.dataset && e.target.dataset.v;
            if (a === 'close') close();
            else if (a === 'fit') fit();
            else if (a === 'one') { const c = center(); zoomAt(1 / k, c[0], c[1]); }
            else if (a === 'in') { const c = center(); zoomAt(1.4, c[0], c[1]); }
            else if (a === 'out') { const c = center(); zoomAt(1 / 1.4, c[0], c[1]); }
        });
        fit();
    }

    thread.addEventListener('dblclick', (event) => {
        const fig = event.target.closest('figure.visual');
        const media = fig && (fig.querySelector('svg') || fig.querySelector('img.generated-img'));
        if (media) openViewer(media);
    });

    thread.addEventListener('click', (event) => {
        const copy = event.target.closest('[data-copy]');
        if (copy) {
            const key = copy.dataset.copy;
            const entry = copySources.get(key);
            const text = entry ? visibleText(entry.text || '', entry.streaming).text : '';
            if (text) {
                post('copy', { text });
                copy.textContent = 'Copied';
                setTimeout(() => { copy.textContent = 'Copy Markdown'; }, 1500);
            }
            return;
        }
        const expand = event.target.closest('[data-expand]');
        if (expand) {
            const fig = expand.closest('figure');
            const media = fig && (fig.querySelector('svg') || fig.querySelector('img.generated-img'));
            if (media) openViewer(media);
            return;
        }
        const button = event.target.closest('[data-save]');
        if (!button) return;
        const fig = button.closest('figure');
        const kind = fig.dataset.kind;
        if (kind === 'chart') {
            post('save', { name: 'chart.png', base64: true, data: fig.querySelector('canvas').toDataURL('image/png').split(',')[1] });
        } else if (kind === 'image') {
            const img = fig.querySelector('img.generated-img');
            if (img && img.src.includes(',')) {
                post('save', { name: 'illustration.png', base64: true, data: img.src.split(',')[1] });
            }
        } else {
            const svg = fig.querySelector('svg');
            if (svg) post('save', { name: (kind === 'mermaid' ? 'diagram' : 'figure') + '.svg', base64: false, data: new XMLSerializer().serializeToString(svg) });
        }
    });

    // ---- Rendering of the thread ----
    function nearBottom() { return window.innerHeight + window.scrollY >= document.body.scrollHeight - 120; }

    function renderReplyBlock(reply, copyKey, streaming, stepInfo) {
        const v = visibleText(reply.answer || '', streaming);
        copySources.set(copyKey, { text: reply.answer || '', streaming });
        const hasPersona = Boolean(reply.authorName && reply.authorName !== 'Assistant');
        const whoInner = hasPersona
            ? '<span class="author-badge">' + esc(reply.authorName) + '</span>' +
              (reply.authorRole ? '<span class="author-role">' + esc(reply.authorRole) + '</span>' : '') +
              (stepInfo ? '<span class="step-pill">' + esc(stepInfo) + '</span>' : '')
            : 'Assistant';
        const copyBtn = (!streaming || v.text) ? '<button data-copy="' + esc(copyKey) + '">Copy Markdown</button>' : '';
        const drawingLabel = v.drawingKind === 'slides' || v.drawingKind === 'presentation' ? 'Building slides…'
            : (v.drawingKind === 'image' ? 'Preparing illustration…' : 'Drawing…');
        const inner = '<div class="answer-header"><div class="who">' + whoInner + '</div>' + copyBtn + '</div>' +
            '<div class="a">' + sanitizeDiscussionHTML(md.render(v.text)) +
            (v.drawing ? '<p class="drawing">' + drawingLabel + '</p>' : '') + '</div>';
        if (!hasPersona) return inner;
        const colorAttr = reply.authorColor ? ' data-color="' + esc(reply.authorColor) + '"' : '';
        return '<div class="expert-reply"' + colorAttr + '>' + inner + '</div>';
    }

    function render() {
        const stick = nearBottom();
        copySources.clear();
        let html = '';
        if (!turns.length && !live) html = '<div id="empty">Ask a question about the project. Choose an expert panel or ask the assistant for visual-first diagrams, charts, and slides.</div>';
        for (const [index, turn] of turns.entries()) {
            html += '<div class="turn"><div class="who">You</div><div class="q">' + esc(turn.question) + '</div>';
            if (Array.isArray(turn.replies) && turn.replies.length) {
                for (const [rIdx, reply] of turn.replies.entries()) {
                    html += renderReplyBlock(reply, 't:' + index + ':' + rIdx, false, null);
                }
            } else {
                html += renderReplyBlock({ authorName: 'Assistant', answer: turn.answer }, String(index), false, null);
            }
            html += '</div>';
        }
        if (live) {
            html += '<div class="turn"><div class="who">You</div><div class="q">' + esc(live.question) + '</div>';
            if (Array.isArray(live.completedReplies)) {
                for (const [cIdx, done] of live.completedReplies.entries()) {
                    html += renderReplyBlock(done, 'lc:' + cIdx, false, null);
                }
            }
            const stepInfo = live.stepCount > 1 && live.stepIndex > 0 ? (live.stepIndex + ' / ' + live.stepCount) : null;
            html += renderReplyBlock({
                authorName: live.authorName || 'Assistant',
                authorRole: live.authorRole || '',
                authorColor: live.authorColor || '',
                answer: live.text || ''
            }, 'live', true, stepInfo);
            html += '<div class="status">' + esc(live.status || 'Working') + '</div>' +
                (live.error ? '<div class="error">' + esc(live.error) + '</div>' : '') + '</div>';
        }
        thread.innerHTML = html;
        hydrate(thread);
        if (stick || (live && !live.text)) window.scrollTo(0, document.body.scrollHeight);
    }

    let timer = null;
    function scheduleRender() {
        if (timer) return;
        timer = setTimeout(() => { timer = null; render(); }, 180);
    }

    // Swift: mvSetTheme('midnight', '#79B8FF', definition) (accent '' or null = the appearance's own).
    window.mvSetTheme = function (id, accent, definition) {
        T.apply(id, accent, definition);
        themeMermaid();
        render();
    };
    window.mvSetTurns = function (json) { turns = JSON.parse(json); render(); window.scrollTo(0, document.body.scrollHeight); };
    window.mvSetLive = function (json) { live = json ? JSON.parse(json) : null; if (live) scheduleRender(); else render(); };
    window.mvScrollToEnd = function () { window.scrollTo(0, document.body.scrollHeight); };

    themeMermaid();
    post('ready', {});
})();
