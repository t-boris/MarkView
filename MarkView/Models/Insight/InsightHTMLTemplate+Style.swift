import Foundation

extension InsightHTMLTemplate {
    // Mirror the iframe srcdoc's section/hero/table/callout/timeline/
    // cards-grid/mermaid/chart styling so the exported standalone site
    // looks the same as the in-app view. Plus minimal mermaid/chart
    // bootstrap scripts (libs are loaded via libRefs above).
    static let inlineCSS = """
    html, body { margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, system-ui, sans-serif; background: #fff; color: #1e1e1e; }
    body { padding: 16px 24px; }
    header.insight-breadcrumbs { padding: 8px 0 12px; border-bottom: 1px solid #e0e0e0; margin-bottom: 16px; font-size: 13px; }
    .crumb { color: #2563eb; text-decoration: none; padding: 2px 6px; border-radius: 3px; }
    .crumb:hover { background: #f0f4ff; }
    .crumb-active { color: #1e1e1e; font-weight: 600; }
    .crumb-sep { color: #999; padding: 0 2px; }
    section.insight-section { margin-bottom: 28px; padding-bottom: 20px; border-bottom: 1px solid #e0e0e0; }
    section.insight-section:last-of-type { border-bottom: none; }
    section.insight-section h2 { font-size: 16px; font-weight: 600; margin: 0 0 8px; color: #2a2a2a; }
    .section-body { font-size: 14px; line-height: 1.6; }
    .section-body img { max-width: 100%; height: auto; }
    section[data-section-type="hero"] h2 { display: none; }
    section[data-section-type="hero"] .section-body h1 { font-size: 22px; line-height: 1.2; margin: 0 0 6px; color: #1e1e1e; font-weight: 700; }
    section[data-section-type="hero"] .section-body h1 + p { font-size: 14px; line-height: 1.5; margin: 0 0 4px; color: #4a4a4a; }
    section[data-section-type="hero"] .section-body p { margin: 4px 0; }
    section[data-section-type="hero"] .section-body { font-size: 13px; }
    .mermaid { max-height: 520px; overflow: hidden; cursor: zoom-in; }
    .mermaid svg { max-width: 100%; height: auto; max-height: 520px; display: block; margin: 0 auto; }
    section[data-section-type="chartJsChart"] .section-body { position: relative; height: 360px; max-height: 50vh; overflow: hidden; }
    section[data-section-type="chartJsChart"] canvas { max-height: 360px !important; max-width: 100% !important; display: block; }
    .section-body table { width: 100%; border-collapse: collapse; margin: 6px 0 12px; font-size: 13px; }
    .section-body th, .section-body td { padding: 6px 10px; border: 1px solid #e0e0e0; text-align: left; vertical-align: top; }
    .section-body th { background: #f5f7fb; font-weight: 600; color: #1e1e1e; }
    .section-body tbody tr:nth-child(odd) td { background: #fafafa; }
    .cards-grid { display: grid !important; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 14px; align-items: stretch; }
    .cards-grid .card, .cards-grid > article { background: #f8f9fb; border: 1px solid #e0e0e0; border-radius: 6px; padding: 12px 14px; min-width: 0; display: flex; flex-direction: column; }
    .cards-grid .card h3, .cards-grid > article h3 { margin: 0 0 6px; font-size: 13px; font-weight: 600; color: #1e1e1e; }
    .cards-grid .card p, .cards-grid > article p { margin: 4px 0; font-size: 12px; line-height: 1.45; }
    .cards-grid .card .meta, .cards-grid > article .meta { font-size: 11px; color: #6b7280; }
    .callout { padding: 10px 14px; border-left: 4px solid #6b7280; background: #f5f7fb; margin: 8px 0; border-radius: 4px; }
    .callout.callout-info { border-color: #3b82f6; background: #eff6ff; }
    .callout.callout-warn { border-color: #f59e0b; background: #fffbeb; }
    .callout.callout-danger { border-color: #ef4444; background: #fef2f2; }
    .callout.callout-tip { border-color: #10b981; background: #ecfdf5; }
    .timeline { list-style: none; padding: 0; margin: 8px 0; border-left: 2px solid #d4d4d4; }
    .timeline li { position: relative; padding: 4px 0 8px 16px; }
    .timeline li::before { content: ''; position: absolute; left: -6px; top: 8px; width: 10px; height: 10px; background: #569cd6; border-radius: 50%; }
    .timeline time { display: inline-block; font-weight: 600; color: #1e1e1e; margin-right: 6px; }
    .deep-dives { margin-top: 10px; display: flex; flex-wrap: wrap; gap: 6px; }
    .deep-dive { background: #f4f4f4; color: #1e1e1e; border: 1px solid #d0d0d0; border-radius: 4px; padding: 4px 10px; font-size: 12px; cursor: pointer; font-family: inherit; text-decoration: none; }
    .deep-dive:hover { background: #e8e8e8; border-color: #909090; }
    pre { background: #f6f8fa; padding: 10px; border-radius: 4px; overflow-x: auto; font-size: 12px; }
    code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
    .inferred { color: #b45309; font-style: italic; border-bottom: 1px dashed #b45309; }
    .mermaid, .section-body canvas, .section-body img { cursor: zoom-in; }
    #lb { position: fixed; inset: 0; z-index: 10000; background: rgba(0,0,0,0.88); display: none; align-items: center; justify-content: center; padding: 32px; box-sizing: border-box; }
    #lb.on { display: flex; }
    #lb .lb-stage { position: relative; width: 100%; height: 100%; overflow: auto; display: flex; align-items: center; justify-content: center; }
    #lb .lb-content { transform-origin: center center; transition: transform 0.18s ease; background: #fff; padding: 16px; border-radius: 6px; cursor: grab; user-select: none; }
    #lb .lb-content svg, #lb .lb-content img, #lb .lb-content canvas { display: block; max-width: none; max-height: none; }
    #lb .lb-bar { position: absolute; top: 16px; right: 16px; display: flex; gap: 6px; background: #fff; padding: 6px 10px; border-radius: 8px; box-shadow: 0 2px 8px rgba(0,0,0,0.3); }
    #lb .lb-bar button { background: #f4f4f4; color: #1e1e1e; border: 1px solid #d0d0d0; border-radius: 4px; padding: 6px 12px; font-size: 14px; cursor: pointer; font-family: inherit; min-width: 36px; }
    #lb .lb-bar button:hover { background: #2563eb; color: #fff; border-color: #2563eb; }
    #lb .lb-bar .lb-pct { display: inline-flex; align-items: center; padding: 0 6px; font-size: 13px; color: #666; min-width: 50px; justify-content: center; }
    /* The exported site follows the system theme. */
    @media (prefers-color-scheme: dark) {
    html, body { background: #1e1e1e; color: #d4d4d4; }
    h1, h2, h3, h4, th, .crumb-active, .timeline time, section.insight-section h2,
    section[data-section-type="hero"] .section-body h1, .cards-grid .card h3, .cards-grid > article h3 { color: #d4d4d4; }
    section[data-section-type="hero"] .section-body h1 + p { color: #a0a0a0; }
    a, .crumb { color: #4a9eff; }
    .crumb:hover { background: #2d2d30; }
    .crumb-sep { color: #808080; }
    header.insight-breadcrumbs, section.insight-section { border-color: #3c3c3c; }
    .section-body th, .section-body td { border-color: #3c3c3c; }
    .section-body th { background: #2d2d30; }
    .section-body tbody tr:nth-child(odd) td { background: #232323; }
    .cards-grid .card, .cards-grid > article { background: #252526; border-color: #3c3c3c; }
    .cards-grid .card .meta, .cards-grid > article .meta { color: #9a9a9a; }
    .callout { background: #252526; border-left-color: #6b7280; }
    .callout.callout-info { background: #1b2838; }
    .callout.callout-warn { background: #2d2614; }
    .callout.callout-danger { background: #2e1a1a; }
    .callout.callout-tip { background: #16281f; }
    .timeline { border-left-color: #3c3c3c; }
    .deep-dive, .dd-btn, .iframe-footer button, #lb .lb-bar button { background: #2d2d30; color: #d4d4d4; border-color: #3c3c3c; }
    .deep-dive:hover, .dd-btn:hover { background: #3c3c3c; border-color: #5a5a5a; }
    .iframe-footer { background: #252526; border-top-color: #3c3c3c; }
    .iframe-footer input#iframe-input-topic, .iframe-footer select { background: #1e1e1e; color: #d4d4d4; border-color: #3c3c3c; }
    pre { background: #252526; color: #d4d4d4; }
    .inferred { color: #e2a93b; border-bottom-color: #e2a93b; }
    .skeleton-loader { background: linear-gradient(90deg, #2d2d30 25%, #3c3c3c 50%, #2d2d30 75%); background-size: 200% 100%; }
    #lb .lb-content, #lb .lb-bar { background: #252526; }
    #lb .lb-bar .lb-pct { color: #a0a0a0; }
    .insight-progress-banner { color: #4a9eff; }
    }
    """
}
