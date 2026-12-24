import Foundation
import CryptoKit

extension InsightHTMLTemplate {
    // MARK: - Content Security Policy (FU-25)

    /// The page's one inline script, as the element's text between `<script>` and `</script>`: it initialises Mermaid and
    /// Chart.js from the markup the assistant was asked to write (`<pre><code class="language-mermaid">`,
    /// `<canvas data-chart='…'>`) and wires the lightbox. It attaches every listener with `addEventListener` or a property,
    /// so the page has no inline handler attribute.
    private static let bootstrapText = "\n" + bootstrapSource + "\n"

    /// The element as it stands in the page. The policy allows exactly these bytes (`bootstrapHash`).
    static let bootstrapElement = "<script>" + bootstrapText + "</script>"

    /// CSP source for the bootstrap: the SHA-256 of the element's text. A page is built from fixed text, so a hash (not a
    /// per-document nonce) keeps the output byte-identical for equal input; a script that arrives in a section the assistant
    /// wrote, or in any title, has other bytes and does not run.
    static let bootstrapHash = "'sha256-" + Data(SHA256.hash(data: Data(bootstrapText.utf8))).base64EncodedString() + "'"

    /// The policy of a cached or exported page (Wave 6 audit T9 #3, FU-25). Scripts: the bundled libraries from `'self'`
    /// (`_assets/` next to the page) and the bootstrap by hash; no `'unsafe-inline'`, so an inline script or handler in a
    /// section the assistant wrote does not run. Styles keep `'unsafe-inline'`: Mermaid puts a `<style>` element and style
    /// attributes into every SVG it draws and the sections carry style attributes, so a page without it loses its diagrams.
    /// A style cannot run script, and the rest of the policy closes the ways to send anything out (`connect-src`, `img-src`,
    /// `font-src` and `default-src`), `object-src`, `base-uri` and `frame-ancestors`.
    static let policy = "default-src 'none'; script-src 'self' \(bootstrapHash); style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self' data:; connect-src 'none'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'"

    /// Names the policy the pages of a cache were written under. `InsightCache` keeps it in the manifest and drops the pages
    /// of any other key, so a page written under an older policy is never served again (the key follows the policy text, which
    /// carries the bootstrap's hash, so changing either one changes the key and nobody has to remember to bump a number).
    static let policyKey = Data(SHA256.hash(data: Data(policy.utf8))).prefix(8).map { String(format: "%02x", $0) }.joined()

    /// The bootstrap's source, indented as the literal needs it.
    private static let bootstrapSource = """
        (function() {
            try {
                if (typeof mermaid !== 'undefined') {
                    mermaid.initialize({ startOnLoad: false, securityLevel: 'loose', flowchart: { htmlLabels: true },
                                         theme: window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'default' });
                    var mNodes = document.querySelectorAll('.mermaid, pre code.language-mermaid, pre.mermaid');
                    for (var i = 0; i < mNodes.length; i++) {
                        var n = mNodes[i];
                        if (n.tagName !== 'DIV') {
                            var pre = (n.tagName === 'CODE') ? n.parentElement : n;
                            if (!pre) continue;
                            var src = (n.textContent || '').trim().replace(/<br\\s*\\/>/gi, '<br>');
                            var d = document.createElement('div');
                            d.className = 'mermaid';
                            d.textContent = src;
                            pre.replaceWith(d);
                        }
                    }
                    try { mermaid.run({ nodes: document.querySelectorAll('.mermaid'), suppressErrors: true }); } catch (e) {}
                }
                if (typeof Chart !== 'undefined') {
                    var canvases = document.querySelectorAll('canvas[data-chart], canvas[data-chart-config]');
                    for (var j = 0; j < canvases.length; j++) {
                        var cv = canvases[j];
                        var s = cv.getAttribute('data-chart') || cv.getAttribute('data-chart-config') || '';
                        if (!s) continue;
                        var clean = s.replace(/"function"\\s*:\\s*"function[\\s\\S]*?"\\s*\\}/g, '"_stripped":true}');
                        try { var cfg = JSON.parse(clean); new Chart(cv, cfg); } catch (e) {}
                    }
                }
                // Lightbox.
                var lb = null, lbContent = null, lbZoom = 1, lbPanX = 0, lbPanY = 0;
                var dragging = false, dsx = 0, dsy = 0, dix = 0, diy = 0;
                function applyTransform() { if (lbContent) lbContent.style.transform = 'translate(' + lbPanX + 'px,' + lbPanY + 'px) scale(' + lbZoom + ')'; }
                function setZoom(z) { lbZoom = Math.max(0.25, Math.min(8, z)); applyTransform(); var p = lb && lb.querySelector('.lb-pct'); if (p) p.textContent = Math.round(lbZoom * 100) + '%'; }
                function close() { if (lb) lb.classList.remove('on'); if (lbContent) lbContent.innerHTML = ''; lbPanX = lbPanY = 0; lbZoom = 1; }
                function ensure() {
                    if (lb) return;
                    lb = document.createElement('div'); lb.id = 'lb';
                    lb.innerHTML = '<div class="lb-stage"><div class="lb-content"></div></div>' +
                        '<div class="lb-bar">' +
                        '<button class="lb-out">−</button><span class="lb-pct">100%</span>' +
                        '<button class="lb-in">+</button><button class="lb-reset">1:1</button>' +
                        '<button class="lb-close">✕</button></div>';
                    document.body.appendChild(lb);
                    lbContent = lb.querySelector('.lb-content');
                    lb.querySelector('.lb-in').onclick = function(e) { e.stopPropagation(); setZoom(lbZoom * 1.25); };
                    lb.querySelector('.lb-out').onclick = function(e) { e.stopPropagation(); setZoom(lbZoom / 1.25); };
                    lb.querySelector('.lb-reset').onclick = function(e) { e.stopPropagation(); lbPanX = lbPanY = 0; setZoom(1); };
                    lb.querySelector('.lb-close').onclick = function(e) { e.stopPropagation(); close(); };
                    lb.addEventListener('click', function(ev) { if (ev.target === lb || (ev.target.classList && ev.target.classList.contains('lb-stage'))) close(); });
                    document.addEventListener('keydown', function(ev) {
                        if (!lb.classList.contains('on')) return;
                        if (ev.key === 'Escape') close();
                        else if (ev.key === '+' || ev.key === '=') setZoom(lbZoom * 1.25);
                        else if (ev.key === '-' || ev.key === '_') setZoom(lbZoom / 1.25);
                        else if (ev.key === '0' || ev.key === '1') { lbPanX = lbPanY = 0; setZoom(1); }
                    });
                    lb.addEventListener('wheel', function(ev) {
                        if (ev.ctrlKey || ev.metaKey) { ev.preventDefault(); setZoom(lbZoom * (ev.deltaY < 0 ? 1.1 : 0.9)); }
                    }, { passive: false });
                    lbContent.addEventListener('mousedown', function(ev) {
                        if (ev.target.closest('.lb-bar')) return;
                        dragging = true; dsx = ev.clientX; dsy = ev.clientY; dix = lbPanX; diy = lbPanY;
                        lbContent.style.transition = 'none'; lbContent.style.cursor = 'grabbing';
                        ev.preventDefault();
                    });
                    document.addEventListener('mousemove', function(ev) {
                        if (!dragging) return;
                        lbPanX = dix + (ev.clientX - dsx); lbPanY = diy + (ev.clientY - dsy);
                        applyTransform();
                    });
                    document.addEventListener('mouseup', function() { if (!dragging) return; dragging = false; if (lbContent) { lbContent.style.transition = ''; lbContent.style.cursor = ''; } });
                }
                function open(el) {
                    ensure();
                    lbContent.innerHTML = '';
                    if (el.classList && el.classList.contains('mermaid')) { var inner = el.querySelector('svg'); if (inner) el = inner; }
                    var clone;
                    if (el.tagName && el.tagName.toUpperCase() === 'CANVAS') {
                        try { var img = document.createElement('img'); img.src = el.toDataURL('image/png'); img.style.width = el.width + 'px'; img.style.height = el.height + 'px'; clone = img; }
                        catch (_) { clone = el.cloneNode(true); }
                    } else if (el.tagName && el.tagName.toLowerCase() === 'svg') {
                        try {
                            var ser = new XMLSerializer();
                            var svgStr = ser.serializeToString(el);
                            var box = el.viewBox && el.viewBox.baseVal;
                            var w = (box && box.width) ? box.width : (el.getBoundingClientRect().width || 800);
                            var h = (box && box.height) ? box.height : (el.getBoundingClientRect().height || 600);
                            var holder = document.createElement('div');
                            holder.style.cssText = 'width:' + (w * 2) + 'px; height:' + (h * 2) + 'px;';
                            holder.innerHTML = svgStr;
                            var ns = holder.querySelector('svg');
                            if (ns) { ns.setAttribute('width', '100%'); ns.setAttribute('height', '100%'); ns.style.maxWidth = 'none'; ns.style.maxHeight = 'none'; }
                            clone = holder;
                        } catch (_) { clone = el.cloneNode(true); }
                    } else { clone = el.cloneNode(true); }
                    lbContent.appendChild(clone);
                    lbPanX = lbPanY = 0; setZoom(1);
                    lb.classList.add('on');
                }
                document.addEventListener('click', function(ev) {
                    var t = ev.target;
                    if (!t || typeof t.closest !== 'function') return;
                    var pick = t.closest('.mermaid, .section-body canvas, .section-body img');
                    if (!pick) return;
                    if (t.closest('.deep-dive, .crumb, .lb-bar, #lb')) return;
                    ev.preventDefault(); ev.stopPropagation();
                    try { open(pick); } catch (_) {}
                }, false);
            } catch (e) {}
        })();
        """
}
