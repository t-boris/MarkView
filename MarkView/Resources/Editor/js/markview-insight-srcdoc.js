        // END STRUCTURED DATA SUPPORT
        // ============================================================================

        // ============================================================================
        // RECURSIVE INSIGHT MODE v2 (state.mode === 'insight')
        //
        // Architecture: ALL LLM-rendered content lives inside a single
        // <iframe sandbox="allow-scripts"> (null-origin). The parent (this scope)
        // owns: chrome (breadcrumbs + status bar), bridge plumbing, blob-URL
        // lifecycle for vendored libs, and message validation.
        //
        // Trust boundary: parent ↔ iframe via postMessage. Strict 5-type allowlist
        // (insightIframeReady, insightDeepDiveClicked, insightBreadcrumbClicked,
        //  insightRequestSave, insightRequestUp). The 5 Swift→JS setters are:
        //  loadInsightSkeleton, updateInsightSection, setInsightError,
        //  setInsightStatus, releaseInsightBlobs.
        //
        // See task 5 / tech-spec Decisions 2, 3, 5, 10, 11.
        // ============================================================================

        // ---------------------------------------------------------------------------
        // Escaping (Decision 10): window.mvKit.escapeHtml (text) and window.mvKit.escapeAttr (attributes) are the SOLE permitted
        // path for any LLM-controlled string entering an HTML or attribute context anywhere in parent JS. Both escape the five
        // metacharacters & < > " ' (escapeAttr also the backtick). For chrome that uses textContent they are not needed; they
        // exist for strings interpolated into srcdoc string construction.
        // ---------------------------------------------------------------------------

        // ---------------------------------------------------------------------------
        // Lib mapping — skeleton drives which vendored libs to materialize as blobs.
        // Prism is always loaded (universal code highlighting). Mermaid only if any
        // section.type === 'mermaidDiagram'. Chart only if 'chartJsChart'. KaTeX only
        // if skeleton.metadata.hasMath === true OR a section declares hasMath.
        // ---------------------------------------------------------------------------
        const INSIGHT_LIB_FILES = {
            // libName: relative path under Resources/Editor/
            mermaid: 'vendor/js/mermaid.min.js',
            chart: 'vendor/js/chart-4.4.9.min.js',
            katex: 'vendor/js/katex.min.js',
            'katex-auto': 'vendor/js/auto-render.min.js',
            prism: 'vendor/js/prism.min.js',
        };
        // KaTeX webfonts list (used only if KaTeX is required) — base64-inlined into
        // CSS @font-face rules per Decision 5 caveats.
        const KATEX_FONTS = [
            'KaTeX_Main-Regular.woff2',
            'KaTeX_Math-Italic.woff2',
        ];

        // Section types that need a library of their own.
        const INSIGHT_SECTION_LIBS = new Map([['mermaidDiagram', 'mermaid'], ['chartJsChart', 'chart']]);

        function computeRequiredLibs(skeleton) {
            const libs = new Set(['prism']);
            if (!skeleton || !Array.isArray(skeleton.sections)) return libs;
            const typed = skeleton.sections.filter(s => s && typeof s.type === 'string');
            for (const s of typed) {
                const lib = INSIGHT_SECTION_LIBS.get(s.type);
                if (lib) libs.add(lib);
            }
            if (declaresMath(skeleton) || typed.some(declaresMath)) {
                libs.add('katex');
                libs.add('katex-auto');
            }
            return libs;
        }

        function declaresMath(node) {
            return Boolean(node.metadata && node.metadata.hasMath === true);
        }

        // ---------------------------------------------------------------------------
        // Lazy lib source caching. Fetches the lib source from app bundle and caches
        // it in state.insightLibBytes so buildInsightSrcdoc can inline only required
        // libraries inside the null-origin sandboxed iframe with nonce-gated CSP.
        // ---------------------------------------------------------------------------
        async function ensureLibSource(libName) {
            if (state.insightLibBytes.has(libName)) {
                return state.insightLibBytes.get(libName);
            }
            const path = INSIGHT_LIB_FILES[libName];
            if (!path) {
                console.warn('[insight] unknown lib name:', libName);
                return null;
            }
            try {
                const resp = await fetch(path);
                if (!resp.ok) throw new Error('HTTP ' + resp.status);
                const src = await resp.text();
                state.insightLibBytes.set(libName, src);
                return src;
            } catch (e) {
                console.warn('[insight] failed to fetch lib', libName, e);
                return null;
            }
        }

        // KaTeX CSS + base64-inlined webfonts (Decision 5 caveat). Returns a string
        // suitable for inlining into iframe srcdoc <style>. Heavy first call; then
        // cached in state.insightLibBytes under key '__katex-css-inline'.
        async function ensureKatexCSSInline() {
            const cacheKey = '__katex-css-inline';
            if (state.insightLibBytes.has(cacheKey)) {
                return state.insightLibBytes.get(cacheKey);
            }
            try {
                const cssResp = await fetch('vendor/css/katex.min.css');
                if (!cssResp.ok) throw new Error('katex.min.css HTTP ' + cssResp.status);
                let css = await cssResp.text();
                for (const fontName of KATEX_FONTS) {
                    css = await inlineKatexFont(css, fontName);
                }
                state.insightLibBytes.set(cacheKey, css);
                return css;
            } catch (e) {
                console.warn('[insight] failed to inline KaTeX CSS:', e);
                return '';
            }
        }

        // Returns the stylesheet with every url(...) of this font replaced by a data:
        // URL. A font that cannot be read leaves the stylesheet as it was, and KaTeX
        // renders with a fallback face.
        async function inlineKatexFont(css, fontName) {
            try {
                const fr = await fetch('vendor/css/fonts/' + fontName);
                if (!fr.ok) return css;
                const b64 = base64OfBytes(new Uint8Array(await fr.arrayBuffer()));
                // KaTeX CSS uses paths like "fonts/KaTeX_Main-Regular.woff2".
                const dataUrl = 'data:font/woff2;base64,' + b64;
                const escapedName = fontName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
                const re = new RegExp('url\\([^)]*' + escapedName + '[^)]*\\)', 'g');
                return css.replace(re, 'url(' + dataUrl + ')');
            } catch (e) {
                console.warn('[insight] KaTeX webfont not inlined, using the fallback face:', fontName, e);
                return css;
            }
        }

        function base64OfBytes(bytes) {
            let binary = '';
            for (let i = 0; i < bytes.byteLength; i++) binary += String.fromCharCode(bytes[i]);
            return btoa(binary);
        }

        // ---------------------------------------------------------------------------
        // Iframe srcdoc builder. Constructs a full self-contained HTML document with
        // CSP meta, inlined nonce-gated lib scripts, section placeholders, and the
        // iframe-side script and stylesheet.
        // ---------------------------------------------------------------------------
        async function buildInsightSrcdoc(skeleton, libOrKatexCSS, maybeKatexCSSInline) {
            const katexCSSInline = passedKatexCSS(libOrKatexCSS, maybeKatexCSSInline);
            const rawNonce = insightScriptNonce();
            const nonceAttr = rawNonce ? (' nonce="' + insightKit().escapeAttr(rawNonce) + '"') : '';
            const csp = insightContentPolicy(rawNonce);
            const title = insightKit().escapeHtml(skeleton && skeleton.title ? skeleton.title : 'Insight');
            const libScripts = insightLibScripts(skeleton, nonceAttr);
            // KaTeX CSS (only if math required and we successfully inlined).
            const katexStyleBlock = katexCSSInline ? '<style>' + katexCSSInline + '</style>' : '';
            const sectionsHTML = insightSectionsHTML(skeleton);
            // AI-generated page text follows the interface scale (mvSetUIScale updates it live).
            const uiScale = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--ui-scale')) || 1;
            const inlineCSS = '\n            :root { --ui-scale: ' + uiScale + '; }' + INSIGHT_PAGE_CSS;
            // The page is born in the app's current theme; applyTheme updates it on a toggle.
            const theme = document.documentElement.getAttribute('data-theme') === 'dark' ? 'dark' : 'light';

            // Compose final document. Note: title/sectionsHTML already escaped.
            const head = '<head>' +
                '<meta http-equiv="Content-Security-Policy" content="' + insightKit().escapeAttr(csp) + '">' +
                '<meta charset="UTF-8">' +
                '<title>' + title + '</title>' +
                '<style>' + inlineCSS + '</style>' +
                katexStyleBlock +
                libScripts +
                '</head>';
            const body = '<body>' +
                '<div id="insight-progress-banner" class="insight-progress-banner">' +
                    '<div class="insight-progress-icon">⚙</div>' +
                    '<div class="insight-progress-text">Initializing…</div>' +
                '</div>' +
                '<h1 class="insight-doc-title">' + title + '</h1>' +
                sectionsHTML +
                INSIGHT_PAGE_FOOTER +
                '<script' + nonceAttr + '>' + INSIGHT_IFRAME_SCRIPT + '</script>' +
                '</body>';
            return '<!DOCTYPE html><html data-theme="' + theme + '">' + head + body + '</html>';
        }

        function insightKit() {
            return /** @type {any} */ (window).mvKit;
        }

        // The stylesheet arrives as the second or the third argument of the builder.
        function passedKatexCSS(second, third) {
            if (typeof third === 'string') return third;
            return typeof second === 'string' ? second : '';
        }

        // Per-load cryptographic CSP nonce (FU-10, AR-02). Empty when absent or
        // malformed, which makes the policy fail closed to 'none'.
        function insightScriptNonce() {
            const nonce = /** @type {any} */ (window).__markviewInsightNonce;
            return typeof nonce === 'string' && /^[A-Za-z0-9+/_=-]+$/.test(nonce) ? nonce : '';
        }

        // CSP per task spec / Decision 10 (null-origin iframe, AR-02).
        function insightContentPolicy(rawNonce) {
            const scriptPolicy = rawNonce ? ("'nonce-" + rawNonce + "'") : "'none'";
            return "default-src 'none'; script-src " + scriptPolicy + "; style-src 'unsafe-inline'; connect-src 'none'; img-src data: blob:; font-src data:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'";
        }

        // Inline required vendored libraries from state.insightLibBytes with </script>
        // escaped as <\/script> so the null-origin sandbox="allow-scripts" iframe
        // executes them without needing allow-same-origin (AR-02).
        function insightLibScripts(skeleton, nonceAttr) {
            const libOrder = ['prism', 'mermaid', 'chart', 'katex', 'katex-auto'];
            const libsNeeded = computeRequiredLibs(skeleton);
            let libScripts = '';
            for (const libName of libOrder) {
                if (!libsNeeded.has(libName)) continue;
                const src = state.insightLibBytes && state.insightLibBytes.get(libName);
                if (typeof src === 'string' && src.length > 0) {
                    const safeSrc = src.replace(/<\/(script)/gi, '<\\/$1');
                    libScripts += '<script' + nonceAttr + '>' + safeSrc + '</script>\n';
                }
            }
            return libScripts;
        }

        // Section placeholders + inline 🤿 deep-dive buttons.
        function insightSectionsHTML(skeleton) {
            const sections = (skeleton && Array.isArray(skeleton.sections)) ? skeleton.sections : [];
            return sections.filter(s => s && typeof s.id === 'string').map(insightSectionHTML).join('');
        }

        function insightSectionHTML(s) {
            const sid = insightKit().escapeAttr(s.id);
            const sTitle = insightKit().escapeHtml(s.title || '');
            const sType = insightKit().escapeAttr(s.type || '');
            const buttonsHTML = insightDeepDiveButtons(s.deepDiveTopics, sid);
            return '<section data-section-id="' + sid + '" data-section-type="' + sType + '">' +
                '<h2 class="section-title">' + sTitle + '</h2>' +
                '<div class="section-body" id="placeholder-' + sid + '">' +
                '<div class="skeleton-loader"></div>' +
                '<div class="skeleton-loader skeleton-loader-short"></div>' +
                '<div class="skeleton-loader"></div>' +
                '</div>' +
                (buttonsHTML ? '<div class="dd-buttons">' + buttonsHTML + '</div>' : '') +
                '</section>';
        }

        function insightDeepDiveButtons(topics, sid) {
            if (!Array.isArray(topics)) return '';
            let buttonsHTML = '';
            topics.forEach(function(topic, idx) {
                if (!topic) return;
                const label = insightKit().escapeHtml(topic.label || '');
                buttonsHTML += '<button class="dd-btn" data-section-id="' + sid + '" data-topic-index="' + idx + '">🤿 ' + label + '</button>';
            });
            return buttonsHTML;
        }

        const INSIGHT_PAGE_FOOTER = '<div class="iframe-footer">' +
            '<button id="iframe-btn-up" title="Up to parent">↑ Up</button>' +
            '<select id="iframe-explore-depth" title="Recursion depth for Explore-all"><option value="1" selected>depth 1</option><option value="2">depth 2</option><option value="3">depth 3</option></select>' +
            '<button id="iframe-btn-explore-all" title="Generate deep-dive pages for EVERY 🤿 topic on this page. Depth>1 means recursively expand each child\'s topics too — cost grows fast.">🤿×N Explore all</button>' +
            '<input id="iframe-input-topic" placeholder="Custom deep-dive topic (e.g. \'Compare auth approaches across the project\')…" />' +
            '<button id="iframe-btn-custom-dd" title="Generate a deep-dive page on this custom topic using all source files">🤿 Explore</button>' +
            '<div class="spacer"></div>' +
            '<button id="iframe-btn-save" title="Export the whole insight tree as a self-contained ZIP website">📦 Export ZIP</button>' +
            '</div>';

        // ---------------------------------------------------------------------------
        // Mode entry/exit. v2 keeps state.mode === 'insight' semantics. Mermaid
        // theme is no longer initialized in main frame — Mermaid lives inside
        // iframe and re-inits on each srcdoc reload.
        // ---------------------------------------------------------------------------
