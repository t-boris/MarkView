        // ---------------------------------------------------------------------------
        // The program of the Insight iframe: section streaming, library start,
        // lightbox, selection popup and the postMessage traffic with the parent.
        // It is a string body (not LLM-derived). LLM strings interpolated INTO the
        // script body MUST go through JSON.stringify. (Currently none are.)
        // ---------------------------------------------------------------------------
        const INSIGHT_IFRAME_SCRIPT = `
            (function() {
                'use strict';
                function postParent(type, payload) {
                    try { window.parent.postMessage({ type: type, payload: payload || {} }, '*'); }
                    catch (e) { /* no-op */ }
                }
                // Diagnostic: log IIFE entry, libs, errors. If only IIFE-START
                // arrives in diag log but no IIFE-END, something between threw.
                postParent('insightDebug', { where: 'iife', msg: 'IIFE-START readyState=' + document.readyState + ' libs={mermaid:' + (typeof mermaid) + ',Chart:' + (typeof Chart) + ',Prism:' + (typeof Prism) + '}' });
                window.addEventListener('error', function(ev) {
                    postParent('insightDebug', { where: 'iframe-window-error', msg: String(ev.message || ev.error || 'unknown') + ' @ ' + (ev.filename || '?') + ':' + (ev.lineno || 0) });
                });
                function escAttr(s) {   // mvkit-exempt: this code runs in the sandboxed Insight iframe, a document without mv-kit.js
                    if (s == null) return '';
                    return String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;');
                }
                // Per-section pending lib-init flag (deferred until section streamed).
                function initSectionLib(sectionId) {
                    var sec = document.querySelector('section[data-section-id="' + escAttr(sectionId) + '"]');
                    if (!sec) {
                        postParent('insightDebug', { where: 'initSectionLib', msg: 'no section element for sid=' + sectionId });
                        return;
                    }
                    var type = sec.getAttribute('data-section-type') || '';
                    var bodyEl = sec.querySelector('.section-body');
                    var bodyLen = bodyEl ? (bodyEl.innerHTML || '').length : -1;
                    var preCount = sec.querySelectorAll('pre').length;
                    var canvasCount = sec.querySelectorAll('canvas').length;
                    var mermaidCount = sec.querySelectorAll('.mermaid, pre code.language-mermaid').length;
                    postParent('insightDebug', { where: 'initSectionLib', msg: 'sid=' + sectionId + ' type=' + type + ' bodyLen=' + bodyLen + ' pre=' + preCount + ' canvas=' + canvasCount + ' mermaid=' + mermaidCount + ' libs={mermaid:' + (typeof mermaid) + ',Chart:' + (typeof Chart) + ',Prism:' + (typeof Prism) + '}' });
                    try {
                        if (type === 'mermaidDiagram' && typeof mermaid !== 'undefined') {
                            // Accept several markup forms — LLM may emit any of:
                            //   <pre><code class="language-mermaid">SRC</code></pre>
                            //   <pre class="mermaid">SRC</pre>
                            //   <pre>graph TD...</pre>  (no class — fallback heuristic)
                            //   <div class="mermaid">SRC</div>
                            // Convert all to canonical <div class="mermaid">.
                            var nodesToConvert = sec.querySelectorAll(
                                'pre code.language-mermaid, pre.mermaid'
                            );
                            for (var i = 0; i < nodesToConvert.length; i++) {
                                var node = nodesToConvert[i];
                                var pre = (node.tagName === 'CODE') ? node.parentElement : node;
                                if (!pre) continue;
                                var src = (node.textContent || '').trim();
                                if (!src) continue;
                                // LLM sometimes emits literal "\\n" instead of newlines
                                // and "<br/>" inside node labels; normalise both.
                                var BS = String.fromCharCode(92);
                                var LF = String.fromCharCode(10);
                                src = src.split(BS + 'n').join(LF);
                                src = src.split(BS + BS).join(BS);
                                src = src.replace(/<br\\s*\\/>/gi, '<br>');
                                var div = document.createElement('div');
                                div.className = 'mermaid';
                                div.textContent = src;
                                pre.replaceWith(div);
                            }
                            // Heuristic fallback: any remaining <pre> whose first
                            // non-blank line starts with a known mermaid keyword.
                            var preList = sec.querySelectorAll('pre');
                            for (var pi = 0; pi < preList.length; pi++) {
                                var p = preList[pi];
                                var ptxt = (p.textContent || '').trim();
                                if (!ptxt) continue;
                                var firstLine = ptxt.split(/\\r?\\n/)[0].trim().toLowerCase();
                                if (/^(graph|flowchart|sequencediagram|classdiagram|statediagram|gantt|pie|gitgraph|journey|erdiagram|mindmap|timeline|quadrantchart)/.test(firstLine)) {
                                    var d = document.createElement('div');
                                    d.className = 'mermaid';
                                    d.textContent = ptxt;
                                    p.replaceWith(d);
                                }
                            }
                            try {
                                mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', flowchart: { htmlLabels: true },
                                                     theme: document.documentElement.getAttribute('data-theme') === 'dark' ? 'dark' : 'default' });
                                mermaid.run({ nodes: sec.querySelectorAll('.mermaid'), suppressErrors: true });
                            } catch (e) { /* per-block recover handled by mermaid */ }
                        } else if (type === 'chartJsChart' && typeof Chart !== 'undefined') {
                            // Phase 2 prompt uses data-chart; older code looked for
                            // data-chart-config. Accept both. LLM sometimes embeds
                            // JS function strings inside the JSON (callback fields)
                            // — strip those before JSON.parse so the rest renders.
                            var canvases = sec.querySelectorAll('canvas[data-chart], canvas[data-chart-config]');
                            for (var j = 0; j < canvases.length; j++) {
                                var cv = canvases[j];
                                if (cv.dataset && cv.dataset.chartRendered === '1') continue;
                                var cfgStr = cv.getAttribute('data-chart') || cv.getAttribute('data-chart-config') || '';
                                if (!cfgStr) continue;
                                var cleaned = cfgStr.replace(/"function"\\s*:\\s*"function[\\s\\S]*?"\\s*\\}/g, '"_stripped":true}');
                                try {
                                    var cfg = JSON.parse(cleaned);
                                    new Chart(cv, cfg);
                                    cv.dataset.chartRendered = '1';
                                } catch (e) {
                                    postParent('insightDebug', { where: 'chart-render', msg: 'sid=' + sectionId + ' parse/init failed: ' + String(e).substr(0, 200) });
                                }
                            }
                        }
                        if (typeof renderMathInElement === 'function') {
                            try { renderMathInElement(sec, { throwOnError: false }); } catch (e) {}
                        }
                        if (typeof Prism !== 'undefined') {
                            try { Prism.highlightAllUnder(sec); } catch (e) {}
                        }
                    } catch (e) { /* swallow lib init errors per section */ }
                }

                // Per-section buffer: HTML chunks streamed by Swift arrive
                // mid-tag (e.g. <canvas data-chart='{partial JSON ...). Calling
                // insertAdjacentHTML on each chunk re-parses fragmentary HTML
                // and the browser treats orphan attributes/text as text nodes
                // OUTSIDE the intended element — producing the "raw attribute
                // text" symptom users saw. Solution: append chunks to a string
                // buffer, flush via innerHTML once on section completion (the
                // initSectionLib trigger). Browser parses the FULL HTML at
                // once and elements like canvas end up correctly formed.
                var sectionBuffers = Object.create(null);
                var flushedSections = Object.create(null);
                function flushSectionBuffer(sectionId) {
                    var ph = document.getElementById('placeholder-' + sectionId);
                    if (!ph) return;
                    var html = sectionBuffers[sectionId] || '';
                    if (!html) return;
                    // innerHTML replaces all children — wipes skeleton loaders
                    // AND any prior partial parse. Browser parses the full
                    // string in one go.
                    try { ph.innerHTML = html; }
                    catch (e) { /* malformed — leave skeleton in place */ }
                    flushedSections[sectionId] = true;
                }

                window.addEventListener('message', function(ev) {
                    var data = ev.data;
                    if (!data || typeof data !== 'object') return;
                    if (typeof data.type !== 'string') return;
                    var p = data.payload || {};
                    if (data.type === 'updateInsightSection') {
                        var sid = String(p.sectionId || '');
                        if (!sid) return;
                        // Buffer the chunk; do NOT touch the DOM yet.
                        if (!sectionBuffers[sid]) sectionBuffers[sid] = '';
                        sectionBuffers[sid] += String(p.htmlChunk || '');
                    } else if (data.type === 'initSectionLib') {
                        var ssid = String(p.sectionId || '');
                        if (ssid) {
                            if (typeof p.html === 'string') sectionBuffers[ssid] = p.html;
                            flushSectionBuffer(ssid);
                        }
                        initSectionLib(ssid);
                    } else if (data.type === 'updateInsightProgress') {
                        // In-iframe progress banner — prominent feedback while
                        // generation is in flight. textContent ONLY (Decision 10).
                        var banner = document.getElementById('insight-progress-banner');
                        if (!banner) return;
                        var textEl = banner.querySelector('.insight-progress-text');
                        if (textEl && p.message != null) {
                            textEl.textContent = String(p.message);
                        }
                        if (p.phase === 'ready') {
                            banner.classList.add('insight-progress-done');
                            setTimeout(function() {
                                if (banner && banner.parentNode) {
                                    banner.parentNode.removeChild(banner);
                                }
                            }, 800);
                        }
                    } else if (data.type === 'setIframeStatus') {
                        // No iframe-side status surface yet; ignore.
                    }
                }, false);

                // 🤿 deep-dive button click delegation.
                document.addEventListener('click', function(ev) {
                    var t = ev.target;
                    if (!t || !t.classList) return;
                    if (t.classList.contains('dd-btn')) {
                        var sid = t.getAttribute('data-section-id') || '';
                        var idx = parseInt(t.getAttribute('data-topic-index') || '0', 10);
                        postParent('insightDeepDiveClicked', { sectionId: sid, topicIndex: idx });
                    } else if (t.id === 'iframe-btn-save') {
                        postParent('insightRequestSave', {});
                    } else if (t.id === 'iframe-btn-up') {
                        postParent('insightRequestUp', {});
                    } else if (t.id === 'iframe-btn-custom-dd') {
                        var inp = document.getElementById('iframe-input-topic');
                        var topic = (inp && inp.value || '').trim();
                        if (!topic) return;
                        var langSel = document.getElementById('iframe-lang');
                        var lang = langSel ? langSel.value : 'auto';
                        postParent('insightRequestCustomDeepDive', { topic: topic, lang: lang });
                        if (inp) inp.value = '';
                    } else if (t.id === 'iframe-btn-explore-all') {
                        var sel = document.getElementById('iframe-explore-depth');
                        var depth = sel ? parseInt(sel.value || '1', 10) : 1;
                        if (!(depth >= 1 && depth <= 3)) depth = 1;
                        var langSel2 = document.getElementById('iframe-lang');
                        var lang2 = langSel2 ? langSel2.value : 'auto';
                        postParent('insightRequestExploreAll', { depth: depth, lang: lang2 });
                    } else if (t.hasAttribute && t.hasAttribute('data-retry-section')) {
                        var rsid = t.getAttribute('data-retry-section') || '';
                        if (rsid) postParent('insightRequestRetrySection', { sectionId: rsid });
                    }
                }, false);

                // Lightbox click-to-zoom for diagrams/charts/images. Builds
                // a fullscreen modal on first click, clones target into it,
                // provides +/-/reset/close + keyboard. Wrapped in try so any
                // closest()/clone failure can't kill iframeReady signal.
                try {
                    var lb = null, lbContent = null, lbZoom = 1, lbPanX = 0, lbPanY = 0;
                    var lbDragging = false, lbDragStartX = 0, lbDragStartY = 0, lbDragInitX = 0, lbDragInitY = 0;
                    function lbApplyTransform() {
                        if (lbContent) lbContent.style.transform = 'translate(' + lbPanX + 'px,' + lbPanY + 'px) scale(' + lbZoom + ')';
                    }
                    function lbSetZoom(z) {
                        lbZoom = Math.max(0.25, Math.min(8, z));
                        lbApplyTransform();
                        var pct = lb && lb.querySelector('.lb-pct');
                        if (pct) pct.textContent = Math.round(lbZoom * 100) + '%';
                    }
                    function lbResetPan() { lbPanX = 0; lbPanY = 0; lbApplyTransform(); }
                    function lbClose() { if (lb) lb.classList.remove('on'); if (lbContent) lbContent.innerHTML = ''; lbPanX = 0; lbPanY = 0; lbZoom = 1; }
                    function lbEnsure() {
                        if (lb) return;
                        lb = document.createElement('div'); lb.id = 'lb';
                        lb.innerHTML = '<div class="lb-stage"><div class="lb-content"></div></div>' +
                            '<div class="lb-bar">' +
                            '<button class="lb-out" title="Zoom out (-)">−</button>' +
                            '<span class="lb-pct">100%</span>' +
                            '<button class="lb-in" title="Zoom in (+)">+</button>' +
                            '<button class="lb-reset" title="Reset (1)">1:1</button>' +
                            '<button class="lb-close" title="Close (Esc)">✕</button>' +
                            '</div>';
                        document.body.appendChild(lb);
                        lbContent = lb.querySelector('.lb-content');
                        lb.querySelector('.lb-in').addEventListener('click', function(e) { e.stopPropagation(); lbSetZoom(lbZoom * 1.25); });
                        lb.querySelector('.lb-out').addEventListener('click', function(e) { e.stopPropagation(); lbSetZoom(lbZoom / 1.25); });
                        lb.querySelector('.lb-reset').addEventListener('click', function(e) { e.stopPropagation(); lbResetPan(); lbSetZoom(1); });
                        lb.querySelector('.lb-close').addEventListener('click', function(e) { e.stopPropagation(); lbClose(); });
                        lb.addEventListener('click', function(ev) {
                            if (ev.target === lb || (ev.target.classList && ev.target.classList.contains('lb-stage'))) lbClose();
                        });
                        document.addEventListener('keydown', function(ev) {
                            if (!lb.classList.contains('on')) return;
                            if (ev.key === 'Escape') lbClose();
                            else if (ev.key === '+' || ev.key === '=') lbSetZoom(lbZoom * 1.25);
                            else if (ev.key === '-' || ev.key === '_') lbSetZoom(lbZoom / 1.25);
                            else if (ev.key === '0' || ev.key === '1') { lbResetPan(); lbSetZoom(1); }
                        });
                        lb.addEventListener('wheel', function(ev) {
                            if (ev.ctrlKey || ev.metaKey) { ev.preventDefault(); lbSetZoom(lbZoom * (ev.deltaY < 0 ? 1.1 : 0.9)); }
                        }, { passive: false });
                        // Drag-to-pan: mousedown anywhere on the content (or
                        // empty stage). Disable smooth-transition while dragging.
                        lbContent.addEventListener('mousedown', function(ev) {
                            if (ev.target.closest('.lb-bar')) return;
                            lbDragging = true;
                            lbDragStartX = ev.clientX; lbDragStartY = ev.clientY;
                            lbDragInitX = lbPanX; lbDragInitY = lbPanY;
                            lbContent.style.transition = 'none';
                            lbContent.style.cursor = 'grabbing';
                            ev.preventDefault();
                        });
                        document.addEventListener('mousemove', function(ev) {
                            if (!lbDragging) return;
                            lbPanX = lbDragInitX + (ev.clientX - lbDragStartX);
                            lbPanY = lbDragInitY + (ev.clientY - lbDragStartY);
                            lbApplyTransform();
                        });
                        document.addEventListener('mouseup', function() {
                            if (!lbDragging) return;
                            lbDragging = false;
                            if (lbContent) { lbContent.style.transition = ''; lbContent.style.cursor = ''; }
                        });
                    }
                    function lbOpen(el) {
                        lbEnsure();
                        lbContent.innerHTML = '';
                        var clone = null;
                        if (el.classList && el.classList.contains('mermaid')) {
                            var inner = el.querySelector('svg');
                            if (inner) el = inner;
                        }
                        if (el.tagName && el.tagName.toUpperCase() === 'CANVAS') {
                            try {
                                var img = document.createElement('img');
                                img.src = el.toDataURL('image/png');
                                img.style.width = el.width + 'px';
                                img.style.height = el.height + 'px';
                                clone = img;
                            } catch (_) { clone = el.cloneNode(true); }
                        } else if (el.tagName && el.tagName.toLowerCase() === 'svg') {
                            try {
                                var box = el.viewBox && el.viewBox.baseVal;
                                var w = (box && box.width) ? box.width : (el.getBoundingClientRect().width || 800);
                                var h = (box && box.height) ? box.height : (el.getBoundingClientRect().height || 600);
                                var holder = document.createElement('div');
                                holder.style.cssText = 'width:' + (w * 2) + 'px; height:' + (h * 2) + 'px;';
                                // A copy of the nodes already on the page: no markup is parsed again, so nothing new can enter (FU-25).
                                var ns = el.cloneNode(true);
                                ns.setAttribute('width', '100%'); ns.setAttribute('height', '100%'); ns.style.maxWidth = 'none'; ns.style.maxHeight = 'none';
                                holder.appendChild(ns);
                                clone = holder;
                            } catch (_) { clone = el.cloneNode(true); }
                        } else {
                            clone = el.cloneNode(true);
                        }
                        if (!clone) clone = el.cloneNode(true);
                        lbContent.appendChild(clone);
                        lbSetZoom(1);
                        lb.classList.add('on');
                    }
                    document.addEventListener('click', function(ev) {
                        var t = ev.target;
                        if (!t || typeof t.closest !== 'function') return;
                        var pick = t.closest('.mermaid, .section-body canvas, .section-body img');
                        if (!pick) return;
                        if (t.closest('.dd-btn, .iframe-footer, .lb-bar, #lb')) return;
                        ev.preventDefault(); ev.stopPropagation();
                        try { lbOpen(pick); } catch (e) { postParent('insightDebug', { where: 'lb-open', msg: String(e).substr(0, 200) }); }
                    }, false);
                } catch (e) { /* lightbox not critical */ }

                // Selection-driven custom deep-dive. Highlight any text in
                // the page → popup appears next to selection → click =
                // sends the selected text as a custom deep-dive topic
                // (same path as the footer 🤿 Explore input).
                try {
                    var selPopup = document.createElement('div');
                    selPopup.id = 'sel-popup';
                    selPopup.innerHTML = '<span>🤿</span><span>Deep dive on this</span>';
                    document.body.appendChild(selPopup);
                    var selText = '';
                    function hideSelPopup() { selPopup.classList.remove('on'); selText = ''; }
                    document.addEventListener('mouseup', function(ev) {
                        if (ev.target && ev.target.id === 'sel-popup') return;
                        if (ev.target && ev.target.closest && ev.target.closest('#sel-popup')) return;
                        // Defer one tick so getSelection reflects the final state.
                        setTimeout(function() {
                            var sel = window.getSelection();
                            var raw = sel ? String(sel.toString() || '').trim() : '';
                            // Skip very short / oversized selections.
                            if (raw.length < 3 || raw.length > 600) { hideSelPopup(); return; }
                            // Position popup just above the selection rect.
                            try {
                                var range = sel.getRangeAt(0);
                                var rect = range.getBoundingClientRect();
                                if (!rect || (rect.width === 0 && rect.height === 0)) { hideSelPopup(); return; }
                                var top = (rect.top + window.scrollY) - 36;
                                var left = (rect.left + window.scrollX) + Math.min(rect.width, 200) - 60;
                                if (top < 8) top = (rect.bottom + window.scrollY) + 8;
                                if (left < 8) left = 8;
                                selPopup.style.top = top + 'px';
                                selPopup.style.left = left + 'px';
                                selText = raw;
                                selPopup.classList.add('on');
                            } catch (e) { hideSelPopup(); }
                        }, 0);
                    });
                    selPopup.addEventListener('click', function(ev) {
                        ev.stopPropagation();
                        if (!selText) return;
                        postParent('insightRequestCustomDeepDive', { topic: selText });
                        hideSelPopup();
                        try { window.getSelection().removeAllRanges(); } catch (_) {}
                    });
                    document.addEventListener('mousedown', function(ev) {
                        if (ev.target && ev.target.closest && ev.target.closest('#sel-popup')) return;
                        hideSelPopup();
                    });
                } catch (e) { /* selection popup not critical */ }

                postParent('insightDebug', { where: 'iife', msg: 'IIFE-END about to signal ready, readyState=' + document.readyState });
                // Signal readiness once DOM is parsed.
                if (document.readyState === 'loading') {
                    document.addEventListener('DOMContentLoaded', function() { postParent('insightIframeReady', {}); });
                } else {
                    postParent('insightIframeReady', {});
                }
            })();
            `;
