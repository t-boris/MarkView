import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView


extension XRayContentHostTests {
    @MainActor func testHistoricalComparisonInWebView() throws {
        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor"))
            .deletingLastPathComponent().path
        let app = NSApplication.shared
        let page = ComparisonPage(editor: editor)
        defer { page.close() }
        let loaded = page.loaded

        page.spin(20) { loaded.done }
        expectDetailed(loaded.done, "shipping editor loaded")
        installComparisonProject(in: page)

        let focusedIds = checkFocusedMap(page)
        checkRemovedFileMarks(page)
        checkRemovedFileDiff(page)
        checkFullMap(page, focusedIds: focusedIds)
        checkFullMapRemovedDiff(page)

        // MARK: Overlays alongside the change (REQ-004), on both maps
        for map in ["full", "focused"] {
            checkOverlays(page, map: map)
        }
        // back to the change's own colours
        _ = page.js("""
        const select = document.getElementById('arch-overlay'); select.value = 'pr'; select.dispatchEvent(new Event('change'));
        await new Promise(r => setTimeout(r, 600)); return 'ok';
        """)

        checkTappingOnFullMap(page)
        checkRiskColour(page)
        checkHoppingBetweenViews(page)
        checkFlaggedFilterDoesNotHide(page)
        checkSourceList(page)

        let picker = checkDatePicker(page)
        let today = picker["today"] as? String ?? ""
        checkHistoryStates(page, today: today)
        checkPickingCommit(page, today: today)
        checkChangingDateAndEscape(page)

        checkProjectViewUnchanged(page)
        checkDateComparisonFromProject(page)
        checkFolderHasNoDateComparison(page)
    }
}

private extension XRayContentHostTests {
    @MainActor func installComparisonProject(in page: ComparisonPage) {
        // The page holds no colours of its own: the app sends it the definition of the window's theme, so this host does the same (Classic Dark,
        // from the bundled Themes folder next to the program). The map is drawn with those tokens (AR-32).
        let classicDark = ThemeLibrary.load(builtInFolder: ThemeCatalog.bundledFolder, userFolder: nil).resolve(.classicDark, systemIsDark: true).definition
        _ = page.js("window.setTheme('classic-dark', null, \(classicDark.webPayload)); return 'ok';")
        _ = page.js(comparisonPrelude + "return 'ready';")
    }

    /// The focused map (the default of the PR X-Ray). Returns the ids of its nodes.
    @MainActor func checkFocusedMap(_ page: ComparisonPage) -> [String] {
        var text = page.js("""
        window.showArchitecture(window.make());
        await window.settle(5);
        const ids = window.cyNow().nodes().map(n => n.id()).sort();
        return JSON.stringify({ ids, overlay: document.getElementById('arch-overlay').value, overlayShown: !document.getElementById('arch-overlay').hidden,
            map: document.getElementById('arch-pr-map').hidden ? 'hidden' : document.querySelector('#arch-pr-map .on').dataset.archPrMap,
            date: !document.getElementById('arch-pr-date').hidden, views: document.querySelector('[data-arch-view]').parentElement.hidden });
        """)
        var focused: [String: Any] = [:]
        if let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { focused = object }
        let focusedIds = focused["ids"] as? [String] ?? []
        expectDetailed(!focusedIds.isEmpty, "the focused map is drawn", text)
        expectDetailed(focusedIds.contains("l:f:src/core/engine.js") && focusedIds.contains("l:f:src/ui/view.js") && focusedIds.contains("l:f:src/core/fresh.js"),
              "focused: the changed and the new files are nodes", "\(focusedIds)")
        expectDetailed(!focusedIds.contains("l:f:src/core/util.js") && !focusedIds.contains("l:f:src/ui/panel.js"), "focused: untouched files are left out", "\(focusedIds)")
        expectDetailed(focusedIds.contains("l:f:src/ui/old-panel.js") && focusedIds.contains("l:f:src/legacy/old.js"),
              "focused: removed files are nodes (REQ-003, DEC-006)", "\(focusedIds)")
        expectDetailed(focused["map"] as? String == "focused", "the PR X-Ray opens on the focused map", text)
        expectDetailed(focused["overlay"] as? String == "pr" && focused["overlayShown"] as? Bool == true, "the overlay menu is shown, starting on the change's own colours", text)
        expectDetailed(focused["date"] as? Bool == true && focused["views"] as? Bool == true, "the date button is shown, the view tabs stay hidden", text)
        return focusedIds
    }

    @MainActor func checkRemovedFileMarks(_ page: ComparisonPage) {
        let text = page.js("""
        return JSON.stringify({ gone: window.info('l:f:src/legacy/old.js'), ui: window.info('l:f:src/ui/old-panel.js'), changed: window.info('l:f:src/core/engine.js') });
        """)
        var facts = parseFacts(text)
        expectDetailed(facts["gone"]?["removed"] as? Int == 1 && (facts["gone"]?["label"] as? String ?? "").hasPrefix("✕ old.js"),
              "focused: a removed file is marked (cross in its name, removed flag)", text)
        expectDetailed(facts["gone"]?["border"] as? String == "dashed" && (facts["gone"]?["halo"] as? Double ?? 0) > 0, "focused: a removed file has a dashed outline and a halo", text)
        expectDetailed((facts["gone"]?["label"] as? String ?? "").contains("removed −40"), "focused: a removed file says how many lines went", text)
        expectDetailed(facts["gone"]?["parent"] as? String == "l:c:core", "focused: a file whose folder is gone stays in the nearest component that is still there (context)", text)
        expectDetailed(facts["ui"]?["parent"] as? String == "l:c:ui", "focused: a file removed from an existing folder stays in that folder's component (context)", text)
        expectDetailed(facts["changed"]?["changed"] as? Int == 1 && (facts["changed"]?["halo"] as? Double ?? 0) > 0 && facts["changed"]?["removed"] as? Int == 0,
              "focused: a changed file carries the change halo, not the removed outline", text)
        expectDetailed((facts["changed"]?["label"] as? String ?? "").contains("+10 −2"), "focused: a changed file counts its lines", text)
    }

    /// A removed file's diff: selecting it shows its change in the details and opens its old text (REQ-003).
    @MainActor func checkRemovedFileDiff(_ page: ComparisonPage) {
        let bridge = page.bridge
        bridge.messages.removeAll()
        let text = page.js("""
        window.node('l:f:src/legacy/old.js').emit('tap');
        await new Promise(r => setTimeout(r, 400));
        return document.getElementById('arch-details').innerText;
        """)
        expectDetailed(text.contains("old.js"), "focused: selecting a removed file shows it in the details", text)
        expectDetailed(bridge.sent("prFileDiff").contains { $0["path"] as? String == "src/legacy/old.js" }, "focused: the diff of a removed file is asked for", "\(bridge.messages)")
        expectDetailed(bridge.sent("openFile").contains { $0["path"] as? String == "src/legacy/old.js" && $0["fromPR"] as? Bool == true },
              "focused: a removed file opens on its change (as it was)", "\(bridge.messages)")
    }

    @MainActor func checkFullMap(_ page: ComparisonPage, focusedIds: [String]) {
        let text = page.js("""
        document.querySelector('[data-arch-pr-map="full"]').click();
        await window.settle(8);
        const ids = window.cyNow().nodes().map(n => n.id()).sort();
        return JSON.stringify({ ids, map: document.querySelector('#arch-pr-map .on').dataset.archPrMap, engine: window.info('l:f:src/core/engine.js'),
            untouched: window.info('l:f:src/core/util.js'), gone: window.info('l:f:src/legacy/old.js'), ui: window.info('l:f:src/ui/old-panel.js'),
            fresh: window.info('l:f:src/core/fresh.js') });
        """)
        var full: [String: Any] = [:]
        if let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { full = object }
        let fullIds = full["ids"] as? [String] ?? []
        expectDetailed(full["map"] as? String == "full", "the Full map switch is on", text)
        expectDetailed(fullIds.contains("l:f:src/core/util.js") && fullIds.contains("l:f:src/ui/panel.js"), "full: the whole architecture is there, also untouched files", "\(fullIds)")
        expectDetailed(fullIds.count > focusedIds.count, "full: more parts than the focused map (\(fullIds.count) > \(focusedIds.count))")
        expectDetailed(fullIds.contains("l:f:src/legacy/old.js") && fullIds.contains("l:f:src/ui/old-panel.js"), "full: removed files are nodes (REQ-003, DEC-006)", "\(fullIds)")
        let fullGone = full["gone"] as? [String: Any] ?? [:]
        expectDetailed(fullGone["removed"] as? Int == 1 && fullGone["border"] as? String == "dashed" && (fullGone["label"] as? String ?? "").hasPrefix("✕ old.js"),
              "full: a removed file is clearly marked", text)
        expectDetailed(fullGone["parent"] as? String == "l:c:core", "full: a removed file stands in the nearest component that is still there", text)
        expectDetailed((full["engine"] as? [String: Any])?["changed"] as? Int == 1, "full: changed parts are highlighted", text)
        expectDetailed((full["fresh"] as? [String: Any])?["changed"] as? Int == 1, "full: a new file is highlighted", text)
        expectDetailed((full["untouched"] as? [String: Any])?["changed"] as? Int == 0 && (full["untouched"] as? [String: Any])?["dimmed"] as? Int == 1,
              "full: with the change's colours the untouched parts step back", text)
    }

    @MainActor func checkFullMapRemovedDiff(_ page: ComparisonPage) {
        let bridge = page.bridge
        bridge.messages.removeAll()
        let text = page.js("""
        window.node('l:f:src/ui/old-panel.js').emit('tap');
        await new Promise(r => setTimeout(r, 400));
        return document.getElementById('arch-details').innerText;
        """)
        expectDetailed(bridge.sent("prFileDiff").contains { $0["path"] as? String == "src/ui/old-panel.js" } && text.contains("old-panel.js"),
              "full: the diff of a removed file is reachable too", text)
    }

    @MainActor func checkOverlays(_ page: ComparisonPage, map: String) {
        let text = page.js("""
        document.querySelector('[data-arch-pr-map="\(map)"]').click();
        await window.settle(5);
        const select = document.getElementById('arch-overlay');
        const out = {};
        for (const overlay of ['complexity', 'size', 'none']) {
            select.value = overlay;
            select.dispatchEvent(new Event('change'));
            await new Promise(r => setTimeout(r, 900));
            out[overlay] = { engine: window.info('l:f:src/core/engine.js'), view: window.info('l:f:src/ui/view.js'), gone: window.info('l:f:src/legacy/old.js'),
                legend: document.getElementById('arch-legend').innerText };
        }
        return JSON.stringify(out);
        """)
        let overlays = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: [String: Any]]) ?? [:]
        for overlay in ["complexity", "size", "none"] {
            let engine = overlays[overlay]?["engine"] as? [String: Any] ?? [:]
            let gone = overlays[overlay]?["gone"] as? [String: Any] ?? [:]
            expectDetailed(engine["changed"] as? Int == 1 && (engine["halo"] as? Double ?? 0) > 0, "\(map)/\(overlay): a changed part is still marked", text)
            expectDetailed((engine["label"] as? String ?? "").contains("+10 −2"), "\(map)/\(overlay): its lines still show in the label", text)
            expectDetailed(gone["removed"] as? Int == 1 && gone["border"] as? String == "dashed", "\(map)/\(overlay): a removed file is still marked", text)
            expectDetailed(engine["dimmed"] as? Int == 0, "\(map)/\(overlay): nothing is dimmed, the overlay stays readable", text)
            expectDetailed((overlays[overlay]?["legend"] as? String ?? "").contains("Halo = changed"), "\(map)/\(overlay): the legend explains the marks", text)
        }
        let complexity = overlays["complexity"]?["engine"] as? [String: Any] ?? [:]
        let calm = overlays["complexity"]?["view"] as? [String: Any] ?? [:]
        expectDetailed(!(complexity["fill"] as? String ?? "").isEmpty && complexity["fill"] as? String != calm["fill"] as? String,
              "\(map)/complexity: the overlay colours the parts (engine.js is more complex than view.js)", text)
        let sizeEngine = overlays["size"]?["engine"] as? [String: Any] ?? [:]
        let sizeView = overlays["size"]?["view"] as? [String: Any] ?? [:]
        expectDetailed((sizeView["w"] as? Double ?? 0) > (sizeEngine["w"] as? Double ?? 0), "\(map)/size: boxes grow with their lines (view.js is longer than engine.js)", text)
    }

    /// Tapping a file on the full map (REQ-003)
    @MainActor func checkTappingOnFullMap(_ page: ComparisonPage) {
        let bridge = page.bridge
        bridge.messages.removeAll()
        _ = page.js("""
        window.showArchitecture(window.make());
        document.querySelector('[data-arch-pr-map="full"]').click();
        await window.settle(8);
        window.node('l:f:src/core/util.js').emit('tap');
        await new Promise(r => setTimeout(r, 300));
        return 'ok';
        """)
        expectDetailed(!bridge.sent("openFile").contains { $0["path"] as? String == "src/core/util.js" },
              "full: selecting an untouched file reads it here, it does not leave the map", "\(bridge.messages)")
        _ = page.js("""
        window.node('l:f:src/core/engine.js').emit('tap');
        await new Promise(r => setTimeout(r, 300));
        return 'ok';
        """)
        expectDetailed(bridge.sent("openFile").contains { $0["path"] as? String == "src/core/engine.js" && $0["fromPR"] as? Bool == true },
              "full: selecting a file of the change opens it on its change", "\(bridge.messages)")
    }

    /// The risk colour belongs to the change's own colours (REQ-004)
    @MainActor func checkRiskColour(_ page: ComparisonPage) {
        let text = page.js("""
        window.showArchitecture(window.make({ analysis: true }));
        await window.settle(5);
        const select = document.getElementById('arch-overlay');
        const out = {};
        for (const overlay of ['pr', 'complexity']) {
            select.value = overlay; select.dispatchEvent(new Event('change'));
            await new Promise(r => setTimeout(r, 900));
            out[overlay] = window.info('l:c:core');
        }
        select.value = 'pr'; select.dispatchEvent(new Event('change'));
        await new Promise(r => setTimeout(r, 600));
        return JSON.stringify(out);
        """)
        let facts = parseFacts(text)
        expectDetailed((facts["pr"]?["label"] as? String ?? "").contains("risk"), "with the change's colours a component shows the risk the analysis gave it", text)
        expectDetailed(!(facts["complexity"]?["label"] as? String ?? "").contains("risk") && facts["complexity"]?["fill"] as? String != facts["pr"]?["fill"] as? String,
              "with another overlay the component is coloured by that overlay, not by the risk", text)
    }

    /// Hopping between the project X-Ray and the change
    @MainActor func checkHoppingBetweenViews(_ page: ComparisonPage) {
        let text = page.js("""
        window.showArchitecture(window.make());
        document.querySelector('[data-arch-pr-map="full"]').click();
        await window.settle(8);
        const inChange = window.node('l:f:src/core/engine.js').length;
        window.showArchitecture(window.make({ project: true, noChange: true }));
        await window.settle(2);
        const inProject = window.node('l:f:src/core/engine.js').length;
        const other = window.make({ project: true, noChange: true }); other.root = '/tmp/other';
        window.showArchitecture(other);
        await window.settle(2);
        window.showArchitecture(window.make());
        await window.settle(8);
        const back = window.node('l:f:src/core/engine.js').length;
        const selected = document.getElementById('arch-details').innerText;
        return JSON.stringify({ inChange, inProject, back, map: document.querySelector('#arch-pr-map .on').dataset.archPrMap, selected });
        """)
        let hop = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        expectDetailed(hop["inChange"] as? Int == 1, "hop: the full map of the change shows its changed file", text)
        expectDetailed(hop["inProject"] as? Int == 0, "hop: what the change opened is not open in the project's own view", text)
        expectDetailed(hop["back"] as? Int == 1 && hop["map"] as? String == "full", "hop: back from another project the full map opens the changed parts again", text)
    }

    /// What was switched on in the project X-Ray (only flagged) does not hide parts of a change, which has no such control.
    @MainActor func checkFlaggedFilterDoesNotHide(_ page: ComparisonPage) {
        let text = page.js("""
        window.showArchitecture(window.make({ project: true, noChange: true }));
        await window.settle(2);
        const select = document.getElementById('arch-overlay');
        select.value = 'complexity'; select.dispatchEvent(new Event('change'));
        const flagged = document.getElementById('arch-flagged');
        flagged.checked = true; flagged.dispatchEvent(new Event('change'));
        await new Promise(r => setTimeout(r, 600));
        window.showArchitecture(window.make());
        document.querySelector('[data-arch-pr-map="focused"]').click();
        await window.settle(5);
        const select2 = document.getElementById('arch-overlay');
        select2.value = 'complexity'; select2.dispatchEvent(new Event('change'));
        await new Promise(r => setTimeout(r, 900));
        const shown = window.cyNow().nodes().map(n => n.id());
        flagged.checked = false; flagged.dispatchEvent(new Event('change'));
        return JSON.stringify({ shown });
        """)
        let flaggedHop = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        let flaggedShown = flaggedHop["shown"] as? [String] ?? []
        expectDetailed(flaggedShown.contains("l:f:src/ui/view.js") && flaggedShown.contains("l:f:src/core/fresh.js"),
              "\"Only flagged\" from the project X-Ray does not hide the changed files of a change", text)
    }

    @MainActor func checkSourceList(_ page: ComparisonPage) {
        let bridge = page.bridge
        bridge.messages.removeAll()
        _ = page.js("""
        const select = document.getElementById('arch-pr-source');
        select.value = 'at:' + 'a'.repeat(40); select.dispatchEvent(new Event('change'));
        await new Promise(r => setTimeout(r, 200));
        select.value = 'local'; select.dispatchEvent(new Event('change'));
        await new Promise(r => setTimeout(r, 200));
        return 'ok';
        """)
        expectDetailed(bridge.sent("showPR").contains { ($0["source"] as? String)?.hasPrefix("at:") == true } && !bridge.sent("openPRXRay").contains { ($0["source"] as? String)?.hasPrefix("at:") == true },
              "choosing a comparison with an earlier commit shows it without starting an AI analysis", "\(bridge.messages)")
        expectDetailed(bridge.sent("openPRXRay").contains { $0["source"] as? String == "local" }, "other sources behave as before", "\(bridge.messages)")
    }
}
