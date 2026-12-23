        // ---------------------------------------------------------------------------
        // Stylesheet of the Insight iframe: skeleton-loader pulse, sections, buttons,
        // lightbox and dark theme. buildInsightSrcdoc puts `--ui-scale` before it.
        // ---------------------------------------------------------------------------
        const INSIGHT_PAGE_CSS = `
            html, body { margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, system-ui, sans-serif; background: #fff; color: #1e1e1e; }
            body { padding: 16px 24px; padding-top: 0; }
            .insight-progress-banner {
                position: sticky;
                top: 0;
                left: 0;
                right: 0;
                z-index: 100;
                margin: 0 -24px 16px;
                background: linear-gradient(90deg, rgba(74,158,255,0.18), rgba(74,158,255,0.06));
                border-bottom: 1px solid rgba(74,158,255,0.35);
                padding: 14px 18px;
                display: flex;
                align-items: center;
                gap: 12px;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif;
                font-size: calc(14px * var(--ui-scale, 1));
                color: #2563eb;
                transition: opacity 0.6s ease-out;
            }
            .insight-progress-icon {
                font-size: calc(18px * var(--ui-scale, 1));
                display: inline-block;
                animation: insight-spin 1.5s linear infinite;
                transform-origin: 50% 50%;
            }
            .insight-progress-text { flex: 1; }
            @keyframes insight-spin {
                from { transform: rotate(0deg); }
                to { transform: rotate(360deg); }
            }
            .insight-progress-banner.insight-progress-done {
                opacity: 0;
                pointer-events: none;
            }
            .insight-progress-banner.insight-progress-done .insight-progress-icon {
                animation: none;
            }
            .insight-doc-title { font-size: calc(20px * var(--ui-scale, 1)); font-weight: 700; margin: 16px 0 16px; }
            section { margin-bottom: 28px; padding-bottom: 20px; border-bottom: 1px solid #e0e0e0; }
            section:last-of-type { border-bottom: none; }
            .section-title { font-size: calc(16px * var(--ui-scale, 1)); font-weight: 600; margin: 0 0 8px; color: #2a2a2a; }
            .section-body { font-size: calc(14px * var(--ui-scale, 1)); line-height: 1.6; }
            .section-body img { max-width: 100%; height: auto; }
            /* Hero: compact. */
            section[data-section-type="hero"] { margin-bottom: 18px; padding-bottom: 14px; }
            section[data-section-type="hero"] .section-title { display: none; }
            section[data-section-type="hero"] .section-body h1 { font-size: calc(22px * var(--ui-scale, 1)); line-height: 1.2; margin: 0 0 6px; color: #1e1e1e; font-weight: 700; }
            section[data-section-type="hero"] .section-body h1 + p { font-size: calc(14px * var(--ui-scale, 1)); line-height: 1.5; margin: 0 0 4px; color: #4a4a4a; }
            section[data-section-type="hero"] .section-body p { margin: 4px 0; }
            section[data-section-type="hero"] .section-body { font-size: calc(13px * var(--ui-scale, 1)); }
            /* Mermaid: cap diagram height; the lightbox shows it full-size. */
            .mermaid { max-height: 520px; overflow: hidden; cursor: zoom-in; }
            .mermaid svg { max-width: 100%; height: auto; max-height: 520px; display: block; margin: 0 auto; }
            /* Chart: cap height + overflow hidden. */
            section[data-section-type="chartJsChart"] .section-body {
                position: relative; height: 360px; max-height: 50vh; overflow: hidden; cursor: zoom-in;
            }
            section[data-section-type="chartJsChart"] canvas {
                max-height: 360px !important; max-width: 100% !important; display: block;
            }
            /* Tables: zebra rows + hover. */
            .section-body table { width: 100%; border-collapse: collapse; margin: 6px 0 12px; font-size: calc(13px * var(--ui-scale, 1)); }
            .section-body th, .section-body td { padding: 6px 10px; border: 1px solid #e0e0e0; text-align: left; vertical-align: top; }
            .section-body th { background: #f5f7fb; font-weight: 600; color: #1e1e1e; }
            .section-body tbody tr:nth-child(odd) td { background: #fafafa; }
            .section-body tbody tr:hover td { background: #f0f4ff; }
            /* Cards grid + Callouts + Timeline. */
            .cards-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); gap: 12px; }
            .cards-grid .card { background: #f8f9fb; border: 1px solid #e0e0e0; border-radius: 6px; padding: 10px 12px; }
            .cards-grid .card h3 { margin: 0 0 6px; font-size: calc(13px * var(--ui-scale, 1)); font-weight: 600; }
            .cards-grid .card p { margin: 4px 0; font-size: calc(12px * var(--ui-scale, 1)); line-height: 1.45; }
            .callout { padding: 10px 14px; border-left: 4px solid #6b7280; background: #f5f7fb; margin: 8px 0; border-radius: 4px; }
            .callout.callout-info { border-color: #3b82f6; background: #eff6ff; }
            .callout.callout-warn { border-color: #f59e0b; background: #fffbeb; }
            .callout.callout-danger { border-color: #ef4444; background: #fef2f2; }
            .callout.callout-tip { border-color: #10b981; background: #ecfdf5; }
            .timeline { list-style: none; padding: 0; margin: 8px 0; border-left: 2px solid #d4d4d4; }
            .timeline li { position: relative; padding: 4px 0 8px 16px; }
            .timeline li::before { content: ''; position: absolute; left: -6px; top: 8px; width: 10px; height: 10px; background: #569cd6; border-radius: 50%; }
            .timeline time { display: inline-block; font-weight: 600; color: #1e1e1e; margin-right: 6px; }
            /* Lightbox modal for click-to-zoom on diagrams/charts/images. */
            #lb {
                position: fixed; inset: 0; z-index: 10000;
                background: rgba(0,0,0,0.88);
                display: none; align-items: center; justify-content: center;
                padding: 32px; box-sizing: border-box;
            }
            #lb.on { display: flex; }
            #lb .lb-stage { position: relative; width: 100%; height: 100%; overflow: auto; display: flex; align-items: center; justify-content: center; }
            #lb .lb-content { transform-origin: center center; transition: transform 0.18s ease; background: #fff; padding: 16px; border-radius: 6px; cursor: grab; user-select: none; }
            #lb .lb-content svg, #lb .lb-content img, #lb .lb-content canvas { display: block; max-width: none; max-height: none; }
            #lb .lb-bar { position: absolute; top: 16px; right: 16px; display: flex; gap: 6px; background: #fff; padding: 6px 10px; border-radius: 8px; box-shadow: 0 2px 8px rgba(0,0,0,0.3); }
            #lb .lb-bar button { background: #f4f4f4; color: #1e1e1e; border: 1px solid #d0d0d0; border-radius: 4px; padding: 6px 12px; font-size: calc(14px * var(--ui-scale, 1)); cursor: pointer; font-family: inherit; min-width: 36px; }
            #lb .lb-bar button:hover { background: #2563eb; color: #fff; border-color: #2563eb; }
            #lb .lb-bar .lb-pct { display: inline-flex; align-items: center; padding: 0 6px; font-size: calc(13px * var(--ui-scale, 1)); color: #666; min-width: 50px; justify-content: center; }
            /* Selection popup — appears on text selection inside the iframe.
               Click → custom deep-dive on the selected text. */
            #sel-popup {
                position: absolute; z-index: 9999;
                display: none;
                background: #1e1e1e; color: #fff;
                border-radius: 6px; padding: 6px 10px;
                box-shadow: 0 4px 12px rgba(0,0,0,0.3);
                font-size: calc(12px * var(--ui-scale, 1)); cursor: pointer;
                user-select: none; white-space: nowrap;
            }
            #sel-popup.on { display: inline-flex; align-items: center; gap: 6px; }
            #sel-popup:hover { background: #2563eb; }
            .skeleton-loader {
                height: 12px; margin: 6px 0; border-radius: 4px;
                background: linear-gradient(90deg, #e8e8e8 25%, #f4f4f4 50%, #e8e8e8 75%);
                background-size: 200% 100%;
                animation: skeleton-pulse 1.4s ease-in-out infinite;
            }
            .skeleton-loader-short { width: 60%; }
            @keyframes skeleton-pulse {
                0% { background-position: 200% 0; }
                100% { background-position: -200% 0; }
            }
            .dd-buttons { margin-top: 10px; display: flex; flex-wrap: wrap; gap: 6px; }
            .dd-btn {
                background: #f4f4f4; color: #1e1e1e; border: 1px solid #d0d0d0; border-radius: 4px;
                padding: 4px 10px; font-size: calc(12px * var(--ui-scale, 1)); cursor: pointer; font-family: inherit;
            }
            .dd-btn:hover { background: #e8e8e8; border-color: #909090; }
            .iframe-footer {
                position: sticky; bottom: 0; left: 0; right: 0;
                background: #fafafa; border-top: 1px solid #e0e0e0;
                padding: 8px 0; margin-top: 24px; display: flex; gap: 8px;
            }
            .iframe-footer .spacer { flex: 1; }
            .iframe-footer input#iframe-input-topic {
                flex: 2; min-width: 220px; max-width: 520px;
                padding: 6px 10px; font-size: calc(12px * var(--ui-scale, 1)); font-family: inherit;
                border: 1px solid #d0d0d0; border-radius: 4px; background: #fff; color: #1e1e1e;
            }
            .iframe-footer input#iframe-input-topic:focus { outline: none; border-color: #2563eb; }
            .iframe-footer select#iframe-explore-depth { padding: 5px 6px; font-size: calc(11px * var(--ui-scale, 1)); border: 1px solid #d0d0d0; border-radius: 4px; background: #fff; color: #1e1e1e; cursor: pointer; }
            .iframe-footer button {
                background: #f4f4f4; color: #1e1e1e; border: 1px solid #d0d0d0; border-radius: 4px;
                padding: 5px 12px; font-size: calc(11px * var(--ui-scale, 1)); cursor: pointer; font-family: inherit;
            }
            .iframe-footer button:hover { background: #2563eb; color: #fff; border-color: #2563eb; }
            pre { background: #f6f8fa; padding: 10px; border-radius: 4px; overflow-x: auto; font-size: calc(12px * var(--ui-scale, 1)); }
            code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
            /* The app's dark theme: the page follows the parent's data-theme (set at build and on toggle). */
            html[data-theme="dark"], html[data-theme="dark"] body { background: #1e1e1e; color: #d4d4d4; }
            html[data-theme="dark"] h1, html[data-theme="dark"] h2, html[data-theme="dark"] h3, html[data-theme="dark"] h4, html[data-theme="dark"] th, html[data-theme="dark"] .crumb-active, html[data-theme="dark"] .timeline time, html[data-theme="dark"] section.insight-section h2,
            html[data-theme="dark"] section[data-section-type="hero"] .section-body h1, html[data-theme="dark"] .cards-grid .card h3, html[data-theme="dark"] .cards-grid > article h3 { color: #d4d4d4; }
            html[data-theme="dark"] section[data-section-type="hero"] .section-body h1 + p { color: #a0a0a0; }
            html[data-theme="dark"] a, html[data-theme="dark"] .crumb { color: #4a9eff; }
            html[data-theme="dark"] .crumb:hover { background: #2d2d30; }
            html[data-theme="dark"] .crumb-sep { color: #808080; }
            html[data-theme="dark"] header.insight-breadcrumbs, html[data-theme="dark"] section.insight-section { border-color: #3c3c3c; }
            html[data-theme="dark"] .section-body th, html[data-theme="dark"] .section-body td { border-color: #3c3c3c; }
            html[data-theme="dark"] .section-body th { background: #2d2d30; }
            html[data-theme="dark"] .section-body tbody tr:nth-child(odd) td { background: #232323; }
            html[data-theme="dark"] .cards-grid .card, html[data-theme="dark"] .cards-grid > article { background: #252526; border-color: #3c3c3c; }
            html[data-theme="dark"] .cards-grid .card .meta, html[data-theme="dark"] .cards-grid > article .meta { color: #9a9a9a; }
            html[data-theme="dark"] .callout { background: #252526; border-left-color: #6b7280; }
            html[data-theme="dark"] .callout.callout-info { background: #1b2838; }
            html[data-theme="dark"] .callout.callout-warn { background: #2d2614; }
            html[data-theme="dark"] .callout.callout-danger { background: #2e1a1a; }
            html[data-theme="dark"] .callout.callout-tip { background: #16281f; }
            html[data-theme="dark"] .timeline { border-left-color: #3c3c3c; }
            html[data-theme="dark"] .deep-dive, html[data-theme="dark"] .dd-btn, html[data-theme="dark"] .iframe-footer button, html[data-theme="dark"] #lb .lb-bar button { background: #2d2d30; color: #d4d4d4; border-color: #3c3c3c; }
            html[data-theme="dark"] .deep-dive:hover, html[data-theme="dark"] .dd-btn:hover { background: #3c3c3c; border-color: #5a5a5a; }
            html[data-theme="dark"] .iframe-footer { background: #252526; border-top-color: #3c3c3c; }
            html[data-theme="dark"] .iframe-footer input#iframe-input-topic, html[data-theme="dark"] .iframe-footer select { background: #1e1e1e; color: #d4d4d4; border-color: #3c3c3c; }
            html[data-theme="dark"] pre { background: #252526; color: #d4d4d4; }
            html[data-theme="dark"] .inferred { color: #e2a93b; border-bottom-color: #e2a93b; }
            html[data-theme="dark"] .skeleton-loader { background: linear-gradient(90deg, #2d2d30 25%, #3c3c3c 50%, #2d2d30 75%); background-size: 200% 100%; }
            html[data-theme="dark"] #lb .lb-content, html[data-theme="dark"] #lb .lb-bar { background: #252526; }
            html[data-theme="dark"] #lb .lb-bar .lb-pct { color: #a0a0a0; }
            html[data-theme="dark"] .insight-progress-banner { color: #4a9eff; }
            `;
