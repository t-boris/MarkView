        function switchToInsightView() {
            state.mode = 'insight';
            if (DOM.editorPane) DOM.editorPane.style.display = 'none';
            if (DOM.previewPane) DOM.previewPane.style.display = 'none';
            if (DOM.insightContainer) {
                DOM.insightContainer.classList.add('visible');
                DOM.insightContainer.style.display = 'flex';
            }
            const wt = document.getElementById('wysiwyg-toolbar');
            if (wt) wt.style.display = 'none';
            if (DOM.statusMode) DOM.statusMode.textContent = 'Insight';
        }

        // Show a prominent in-tab "generating" placeholder BEFORE the iframe
        // srcdoc is built (Phase 1 LLM call ~30-60s). Without this the user
        // sees a blank pane during Phase 1 and assumes nothing is happening.
        // Replaced with the iframe content once `loadInsightSkeleton` runs
        // (the iframe element overwrites this overlay area).
        function showInsightLoadingOverlay(message) {
            if (!DOM.insightContainer) return;
            switchToInsightView();
            // Hide the iframe element while overlay is up.
            setInsightIframeDisplay('none');
            const overlay = document.getElementById('insight-loading-overlay');
            if (!overlay) {
                const created = buildInsightLoadingOverlay(message);
                ensureInsightSpinStyle();
                if (DOM.insightContainer && getComputedStyle(DOM.insightContainer).position === 'static') {
                    DOM.insightContainer.style.position = 'relative';
                }
                DOM.insightContainer.appendChild(created);
            } else {
                const sub = document.getElementById('insight-loading-sub');
                if (sub && message != null) sub.textContent = String(message);
            }
        }

        function setInsightIframeDisplay(display) {
            const frame = state.insightIframe || DOM.insightIframe;
            if (frame) frame.style.display = display;
        }

        function buildInsightLoadingOverlay(message) {
            const overlay = document.createElement('div');
            overlay.id = 'insight-loading-overlay';
            overlay.style.cssText = 'position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:18px;font-family:-apple-system,system-ui,sans-serif;background:var(--bg-primary,#1e1e1e);color:var(--text-primary,#d4d4d4);padding:40px;text-align:center;';
            const spinner = document.createElement('div');
            spinner.style.cssText = 'width:48px;height:48px;border:4px solid #3c3c3c;border-top-color:#569cd6;border-radius:50%;animation:insight-spin 1s linear infinite;';
            overlay.appendChild(spinner);
            const title = document.createElement('div');
            title.id = 'insight-loading-title';
            title.style.cssText = 'font-size:calc(18px * var(--ui-scale, 1));font-weight:600;';
            title.textContent = 'Generating insight…';
            overlay.appendChild(title);
            const sub = document.createElement('div');
            sub.id = 'insight-loading-sub';
            sub.style.cssText = 'font-size:calc(13px * var(--ui-scale, 1));color:var(--text-secondary,#808080);max-width:480px;line-height:1.5;';
            sub.textContent = message || 'Phase 1: analysing files (typically 30–60 s)…';
            overlay.appendChild(sub);
            return overlay;
        }

        function ensureInsightSpinStyle() {
            if (document.getElementById('insight-loading-style')) return;
            const st = document.createElement('style');
            st.id = 'insight-loading-style';
            st.textContent = '@keyframes insight-spin { to { transform: rotate(360deg); } }';
            document.head.appendChild(st);
        }

        function hideInsightLoadingOverlay() {
            const overlay = document.getElementById('insight-loading-overlay');
            if (overlay && overlay.parentNode) overlay.parentNode.removeChild(overlay);
            setInsightIframeDisplay('');
        }

        function leaveInsightView() {
            // Hide container only — Decision 11 places blob URL revocation under
            // Swift `releaseInsightBlobs` ownership at tab close.
            if (DOM.insightContainer) {
                DOM.insightContainer.classList.remove('visible');
                DOM.insightContainer.style.display = 'none';
            }
        }

        // ---------------------------------------------------------------------------
        // Breadcrumbs (chrome — main frame). Uses textContent (no escape needed).
        // ---------------------------------------------------------------------------
        function renderInsightBreadcrumbs(crumbs) {
            const bar = DOM.insightBreadcrumbs;
            if (!bar) return;
            while (bar.firstChild) bar.removeChild(bar.firstChild);
            const arr = Array.isArray(crumbs) ? crumbs : [];
            bar.appendChild(insightUpButton(arr.length > 1));
            bar.appendChild(insightRegenerateButton());
            arr.forEach(function(crumb, idx) {
                appendInsightCrumb(bar, crumb, idx === arr.length - 1);
            });
        }

        // Up button — disabled at root, clickable otherwise. Always visible
        // so the user has an obvious back affordance regardless of whether
        // they noticed the breadcrumb chain.
        function insightUpButton(hasParent) {
            const upBtn = document.createElement('button');
            upBtn.className = 'insight-up-btn';
            upBtn.title = hasParent ? 'Back to parent' : 'Already at root';
            upBtn.textContent = '↑ Up';
            upBtn.disabled = !hasParent;
            if (hasParent) {
                upBtn.addEventListener('click', function() {
                    sendToSwift('insightRequestUp', { sessionId: state.insightSessionId });
                });
            }
            return upBtn;
        }

        // Regenerate button — wipes persistent snapshot for this folder
        // and re-runs Phase 1 + Phase 2. Confirmation prompt because
        // re-running costs real LLM tokens (~60-90 s and a few cents).
        function insightRegenerateButton() {
            const regenBtn = document.createElement('button');
            regenBtn.className = 'insight-up-btn';
            regenBtn.title = 'Discard cached insight and regenerate from scratch (uses LLM tokens)';
            regenBtn.textContent = '⟳ Regenerate';
            regenBtn.addEventListener('click', function() {
                // No window.confirm() — WKWebView silently returns false
                // for JS confirm dialogs unless a WKUIDelegate is wired.
                // The button label + tooltip already warn about LLM cost;
                // user clicked intentionally.
                sendToSwift('insightRequestRegenerate', { sessionId: state.insightSessionId });
            });
            return regenBtn;
        }

        // One breadcrumb; every crumb but the current one navigates and is followed by a separator.
        function appendInsightCrumb(bar, crumb, isLast) {
            const item = document.createElement('span');
            item.className = 'insight-breadcrumb-item' + (isLast ? ' current' : '');
            item.textContent = (crumb && crumb.title) ? String(crumb.title) : '(untitled)';
            if (isLast) {
                bar.appendChild(item);
                return;
            }
            const nodeId = (crumb && crumb.nodeId) ? String(crumb.nodeId) : null;
            item.addEventListener('click', function() {
                sendToSwift('insightBreadcrumbClicked', {
                    sessionId: state.insightSessionId,
                    nodeId: nodeId,
                });
            });
            bar.appendChild(item);
            const sep = document.createElement('span');
            sep.className = 'insight-breadcrumb-sep';
            sep.textContent = '›';
            bar.appendChild(sep);
        }

        // ---------------------------------------------------------------------------
        // Status bar (chrome — main frame).
        // ---------------------------------------------------------------------------
        function setStatusBar(message, phase, isError) {
            const bar = DOM.insightStatusBar;
            if (!bar) return;
            const next = message == null ? '' : String(message);
            const changed = (bar.textContent !== next);
            // textContent ONLY (Decision 10 escape policy) — never innerHTML on
            // LLM-derived strings. Status messages are Swift-side literals here
            // but the policy is uniform regardless of provenance.
            bar.textContent = next;
            bar.classList.remove('phase-1', 'phase-2', 'ready', 'error');
            if (isError) bar.classList.add('error');
            else if (phase === 'phase-1' || phase === 'phase-2' || phase === 'ready') bar.classList.add(phase);
            // Brief pulse so the user notices status changes during long generation.
            if (changed && next !== '') {
                bar.classList.remove('insight-status-pulse');
                // Force reflow so re-adding the class restarts the animation.
                // Reading offsetWidth is the canonical idiom; void cast to mute
                // the unused-expression lint signal.
                void bar.offsetWidth;
                bar.classList.add('insight-status-pulse');
            }
        }

        // ---------------------------------------------------------------------------
        // Iframe load timeout (10s). If the iframe never posts insightIframeReady,
        // surface a retryable error and tear down the iframe.
        // ---------------------------------------------------------------------------
        function handleIframeLoadTimeout(sessionId) {
            // Guard against race: tab closed before timeout fired.
            if (!state.insightIframe) return;
            if (state.insightIframeReady) return;
            if (state.insightSessionId !== sessionId) return;
            console.warn('[insight] iframe failed to load within 10s for session', sessionId);
            setStatusBar('iframe failed to load within 10s', null, true);
            // Tear down by clearing srcdoc; Swift can call loadInsightSkeleton again to retry.
            try {
                state.insightIframe.removeAttribute('srcdoc');
            } catch (e) {
                console.warn('[insight] could not clear the iframe after the load timeout; the error status stays:', e);
            }
        }

        function startIframeLoadTimer(sessionId) {
            if (state.insightLoadTimer) {
                clearTimeout(state.insightLoadTimer);
                state.insightLoadTimer = null;
            }
            state.insightLoadTimer = setTimeout(function() {
                handleIframeLoadTimeout(sessionId);
            }, 10000);
        }

        function clearIframeLoadTimer() {
            if (state.insightLoadTimer) {
                clearTimeout(state.insightLoadTimer);
                state.insightLoadTimer = null;
            }
        }

        // ---------------------------------------------------------------------------
        // CDN strip (Decision 10). Removes <script src="https://..."> /
        // <script src="//..."> and <link rel="prefetch|preconnect|dns-prefetch">
        // BEFORE forwarding chunks to iframe. Replaced with HTML comment for
        // visibility. Iframe sandbox CSP `connect-src 'none'` is the second line
        // of defense (per task spec edge cases).
        // ---------------------------------------------------------------------------
