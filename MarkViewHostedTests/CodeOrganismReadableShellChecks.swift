import Foundation
import MarkViewCore
import AppKit
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    /// Readable Shell view (REQ-005): nothing written over the stage covers another label or a panel, at two window
    /// sizes, in both themes, across camera steps and with systems, routes and an organ picked.
    @MainActor
    func checkReadableShell(web: WKWebView, window: NSWindow) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/OrganismSystems")
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-shell-\(UUID().uuidString)")
        try await Task.detached { try FileManager.default.copyItem(at: fixture, to: repo) }.value
        defer { try? FileManager.default.removeItem(at: repo) }
        let store = CodeOrganismStore(host: OrganismTestHost(project: repo))
        await store.build(root: repo)?.value
        XCTAssertNil(store.state.error)
        let state = try organismStateJSON(store.state)
        let original = window.frame
        defer { window.setFrame(original, display: false) }
        for (size, theme) in [(NSSize(width: 1500, height: 800), "dark"), (NSSize(width: 1100, height: 700), "light")] {
            window.setContentSize(size)
            web.frame = NSRect(origin: .zero, size: size)
            let text = try await organismScriptResult(web, readableShellScript, arguments: ["root": repo.path, "json": state, "theme": theme], missing: "{}")
            try checkReadableReport(text, size: size, theme: theme)
        }
    }

    private func checkReadableReport(_ text: String, size: NSSize, theme: String) throws {
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let label = "\(Int(size.width))x\(Int(size.height)) \(theme): \(text)"
        XCTAssertNil(report["error"], label)
        XCTAssertEqual(report["count"] as? Int, 0, "Labels over labels, panels or the edge of the view, " + label)
        XCTAssertEqual(report["frames"] as? Int, 60, label)
        XCTAssertGreaterThan(report["organNames"] as? Int ?? 0, 60, "Organs are named in the views that were counted, " + label)
        XCTAssertGreaterThan(report["routeLines"] as? Int ?? 0, 0, "Routes were drawn in the views that were counted, " + label)
    }
}

/// Sweeps the camera over the systems views and reports labels that cross each other, a panel or the edge.
private let readableShellScript = """
    try {
        window.showArchitecture({root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Shop'}], edges: []}],
            coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}});
        document.querySelector('[data-arch-view="organism"]').click();
        document.documentElement.dataset.theme = theme;
        window.setOrganismState(root, JSON.parse(json));
        window.MVArchitecture.organism.setTheme();
        const view = document.getElementById('arch-organism');
        const stage = view.querySelector('.organism-stage-wrap');
        // A frame of the page, where the page is drawing; the wait alone where it is not.
        let drawn = 0;
        const settle = async () => {
            await Promise.race([new Promise(r => requestAnimationFrame(() => { drawn += 1; r(); })), new Promise(r => setTimeout(r, 300))]);
            await new Promise(r => setTimeout(r, 350));
        };
        const shown = el => !el.hidden && el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
        const box = el => { const r = el.getBoundingClientRect(); return { l: r.left, t: r.top, r: r.right, b: r.bottom, name: (el.className + ' ' + el.textContent).slice(0, 60) }; };
        const cross = (a, b) => a.l < b.r - 0.5 && a.r > b.l + 0.5 && a.t < b.b - 0.5 && a.b > b.t + 0.5;
        const problems = [];
        let frames = 0, organNames = 0, routeLines = 0;
        function count(tag) {
            frames += 1;
            const labels = Array.from(stage.querySelectorAll('.organism-label, .organism-system-map .organism-route-label')).filter(shown).map(box);
            const host = stage.firstElementChild;
            const panels = Array.from(stage.children).filter(el => el !== host && shown(el)).map(box).filter(p => p.r - p.l > 6 && p.b - p.t > 6);
            const edge = stage.getBoundingClientRect();
            organNames += stage.querySelectorAll('.organism-label.is-region-organ:not([hidden])').length;
            for (let i = 0; i < labels.length; i++) {
                const a = labels[i];
                if (a.l < edge.left - 0.5 || a.r > edge.right + 0.5 || a.t < edge.top - 0.5 || a.b > edge.bottom + 0.5) problems.push(tag + ': outside the view: ' + a.name);
                for (const p of panels) if (cross(a, p)) problems.push(tag + ': on a panel: ' + a.name + ' / ' + p.name);
                for (let j = i + 1; j < labels.length; j++) if (cross(a, labels[j])) problems.push(tag + ': ' + a.name + ' / ' + labels[j].name);
            }
            // A quiet route has no label: every label of the system map belongs to a stub, a lit or the current route.
            const lines = Array.from(stage.querySelectorAll('.organism-system-map .organism-route-line')).filter(el => !el.hidden);
            const named = Array.from(stage.querySelectorAll('.organism-system-map .organism-route-label')).filter(el => !el.hidden).length;
            const mayName = lines.filter(el => el.matches('.is-stub, .is-lit, .is-current')).length;
            routeLines += lines.length;
            if (named > mayName) { problems.push(tag + ': ' + named + ' route labels for ' + mayName + ' named routes'); }
        }
        const nav = text => Array.from(view.querySelectorAll('.organism-nav-btn')).find(b => b.textContent.trim() === text);
        async function sweep(tag) {
            for (const step of ['', '+', '+', '←', '↑', '−', '−', '−', '→', '→', '↓', '⌖ Fit']) {
                if (step) nav(step).click();
                await settle();
                count(tag + ' ' + (step || 'start'));
            }
        }
        const labelsOn = view.querySelector('button[data-organism-control="labels"]');
        if (labelsOn.getAttribute('aria-pressed') === 'false') labelsOn.click();
        view.querySelector('[data-organism-control="system-index"]').click();
        view.querySelector('[data-full-anatomy]').click();
        await settle();
        await sweep('all systems');
        view.querySelector('[data-legend-system="nervous"]').click();
        await new Promise(r => setTimeout(r, 1800));
        await sweep('one system');
        view.querySelector('[data-legend-system="nervous"]').click();
        await new Promise(r => setTimeout(r, 1800));
        view.querySelector('[data-organism-control="system-index"]').click();
        for (const id of ['exchange', 'transport']) {
            view.querySelector('.organism-inspector-body [data-system-view="' + id + '"]').click();
            await settle();
            await sweep(id + ' routes');
            view.querySelector('[data-organism-control="system-index"]').click();
        }
        const organ = stage.querySelector('.organism-label.is-region-organ:not([hidden])');
        if (organ) { organ.click(); await settle(); await sweep('organ selected'); }
        return JSON.stringify({ frames, drawn, organNames, routeLines, problems: problems.slice(0, 8), count: problems.length });

    } catch (error) {
        return JSON.stringify({ error: String(error) + " · " + error.stack });
    }
    """
