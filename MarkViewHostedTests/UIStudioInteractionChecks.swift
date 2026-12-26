// Zoom, interact and select modes, restoration steps and the build error overlay report.
import Foundation
import XCTest

@testable import MarkView

/// What a person does with the preview, and what the runtime reports back.
enum StudioInteractionChecks: StudioWebChecks {
    /// Zoom keeps the viewport (PRE-03); a click in interact mode reaches the element.
    @MainActor
    static func zoomAndInteract(_ harness: UIStudioWebHarness) async {
        // Zoom keeps the application's viewport (PRE-03).
        watchdog.reached("Zoom keeps the application's viewport")
        let size = await harness.js("return innerWidth + 'x' + innerHeight;") as? String
        check("the page keeps its 800x600 viewport at 50 % zoom", size == "800x600", size ?? "nil")
        let shown = harness.webView.convert(harness.webView.bounds, to: nil).size
        check("the preview is drawn at half size", abs(shown.width - 400) < 1 && abs(shown.height - 300) < 1, "\(shown)")

        // Interact mode: a click reaches the element and runs its action.
        watchdog.reached("Interact mode")
        harness.click(cssX: 200, y: 125)
        await harness.waitUntil(2.0) { (await harness.js("return window.bought || 0;") as? NSNumber)?.intValue == 1 }
        let bought = await harness.js("return window.bought || 0;") as? NSNumber
        check("a click in interact mode runs the element's action at 50 % zoom", bought?.intValue == 1, "\(bought ?? -1)")
    }

    /// The pick, and the number of events reported before it.
    @MainActor
    static func selectMode(_ harness: UIStudioWebHarness) async -> (picked: [String: Any]?, mark: Int) {
        // Select mode: the click selects and does not run the action (PRE-01, PRE-02).
        watchdog.reached("Select mode")
        let selectMark = harness.events.count
        _ = await harness.js("window.__drawErrors = []; addEventListener('error', e => window.__drawErrors.push(e.message), true); return 1;")
        let picking = Task { @MainActor in await harness.js("return await Promise.race([window.__markviewStudio.pick(), new Promise(r => setTimeout(() => r(null), 8000))]);") }
        await harness.settle(0.1)
        harness.move(cssX: 200, y: 125)
        harness.click(cssX: 200, y: 125)
        let picked = await picking.value as? [String: Any]
        let boughtAfter = await harness.js("return window.bought || 0;") as? NSNumber
        check("select mode picks the element under the pointer", (picked?["tag"] as? String)?.hasPrefix("button#buy") == true,
              "\(picked?["tag"] ?? "nil")")
        check("select mode does not run the element's action", boughtAfter?.intValue == 1, "\(boughtAfter ?? -1)")
        let rect = picked?["rect"] as? [String: Any]
        check("the selection's geometry is in page pixels", (rect?["x"] as? NSNumber)?.intValue == 100 && (rect?["width"] as? NSNumber)?.intValue == 200,
              "\(rect ?? [:])")
        if let picked, let context = StudioSelectionContext(picked) {
            check("the selection is described for the assistant", context.selector.contains("buy") && context.instanceCount >= 1, context.selector)
        } else {
            check("the selection is described for the assistant", false)
        }
        return (picked, selectMark)
    }

    /// BUG-086, parent navigation and the source boundary of what was picked.
    @MainActor
    static func selectionBoxes(_ harness: UIStudioWebHarness, picked: [String: Any]?, since selectMark: Int) async {
        // BUG-086: drawing the hover and selection boxes must not throw. A name clash once replaced the drawing function with
        // the scenario's location, so every redraw reported "Script error." and the dev server's overlay covered the page.
        _ = await harness.js("return window.__markviewStudio.selectMatching('#buy', 0) ? 1 : 0;")
        await harness.settle(0.25)
        let drawErrors = await harness.js("return window.__drawErrors.join(' | ');") as? String
        let reportedErrors = harness.events.dropFirst(selectMark).filter { $0.kind == .runtimeError }.map(\.detail)
        check("BUG-086 hovering and selecting draws the boxes without a page error", drawErrors == "" && reportedErrors.isEmpty,
              "\(drawErrors ?? "nil") \(reportedErrors.joined(separator: " | "))")
        let parent = await harness.js("return window.__markviewStudio.parent();") as? [String: Any]
        check("parent navigation selects the enclosing element", (parent?["tag"] as? String)?.hasPrefix("body") == true, "\(parent?["tag"] ?? "nil")")
        check("an element without development source metadata says so", (picked?["boundary"] as? String)?.contains("No development source metadata") == true,
              "\(picked?["boundary"] ?? "nil")")
    }

    @MainActor
    static func canvas(_ harness: UIStudioWebHarness) async {
        // A canvas has nothing inside it to select: the boundary is disclosed (PRE-07).
        watchdog.reached("A canvas has nothing inside it to select")
        let pickingCanvas = Task { @MainActor in await harness.js("return await Promise.race([window.__markviewStudio.pick(), new Promise(r => setTimeout(() => r(null), 8000))]);") }
        await harness.settle(0.1)
        harness.move(cssX: 450, y: 125)
        harness.click(cssX: 450, y: 125)
        let canvas = await pickingCanvas.value as? [String: Any]
        check("a canvas discloses that what it draws cannot be selected", (canvas?["boundary"] as? String)?.contains("canvas") == true,
              "\(canvas?["tag"] ?? "nil") \(canvas?["boundary"] ?? "nil")")
    }

    @MainActor
    static func scrolledPage(_ harness: UIStudioWebHarness) async {
        // Scrolled page, still at 50 % zoom: the element under the pointer is selected and its geometry follows the scroll (PRE-02).
        watchdog.reached("Scrolled page, still at 50 % zoom")
        _ = await harness.js("window.scrollTo(0, 700); await new Promise(r => setTimeout(r, 30)); return scrollY;")
        let pickingFar = Task { @MainActor in await harness.js("return await Promise.race([window.__markviewStudio.pick(), new Promise(r => setTimeout(() => r(null), 8000))]);") }
        await harness.settle(0.1)
        harness.move(cssX: 200, y: 225)
        harness.click(cssX: 200, y: 225)
        let far = await pickingFar.value as? [String: Any]
        let farRect = far?["rect"] as? [String: Any]
        check("a scrolled page selects the element under the pointer", (far?["tag"] as? String)?.hasPrefix("button#far") == true
              && (farRect?["y"] as? NSNumber)?.intValue == 200, "\(far?["tag"] ?? "nil") \(farRect ?? [:])")
        let farClicked = await harness.js("return window.farClicked === true;") as? Bool
        check("selecting on a scrolled page does not run the action", farClicked == false)
        _ = await harness.js("window.scrollTo(0, 800); await new Promise(r => setTimeout(r, 30)); return scrollY;")
        let moved = (await harness.js("return window.__markviewStudio.selected();") as? [String: Any])?["rect"] as? [String: Any]
        check("the selection's geometry follows a later scroll", (moved?["y"] as? NSNumber)?.intValue == 100, "\(moved ?? [:])")
        _ = await harness.js("window.scrollTo(0, 0); return window.__markviewStudio.setSelecting(false);")
    }

    @MainActor
    static func replay(_ harness: UIStudioWebHarness) async {
        // Restoration steps replay (SCN-02).
        watchdog.reached("Restoration steps replay")
        let replay = await harness.js("return await window.__markviewStudio.replay(steps);",
                                      ["steps": [["action": "type", "selector": "[data-testid=\"name\"]", "text": "Delta"],
                                                 ["action": "click", "selector": "[data-testid=\"buy\"]"]]]) as? [String: Any]
        let typed = await harness.js("return document.getElementById('name').value + ' ' + window.bought;") as? String
        check("restoration steps replay", replay?["ok"] as? Bool == true && typed == "Delta 2", "\(replay ?? [:]) \(typed ?? "nil")")
    }

    @MainActor
    static func buildErrorOverlay(_ harness: UIStudioWebHarness) async {
        // A build error overlay of the dev server is reported (EDIT-08).
        watchdog.reached("A build error overlay of the dev server is reported")
        _ = await harness.js("document.body.appendChild(document.createElement('vite-error-overlay')).textContent = 'Failed to compile App.tsx'; return true;")
        await harness.waitUntil(3.0) { harness.events.contains { $0.kind == .buildError } }
        check("the dev server's build error overlay is reported", harness.events.contains { $0.kind == .buildError },
              harness.events.map(\.kind.rawValue).joined(separator: ","))
    }

    /// BUG-067
    @MainActor
    static func nextIssues(_ harness: UIStudioWebHarness) async {
        // BUG-067: the overlay going away is reported (empty detail); Next.js shows every issue in one dialog
        // and only its "Build Error" is a build failure; the same build error coming back is reported again.
        watchdog.reached("Next.js issues are told apart from build errors")
        var mark = harness.events.count
        _ = await harness.js("document.querySelector('vite-error-overlay').remove(); return true;")
        await harness.waitUntil(3.0) { harness.details(.buildError, since: mark) == [""] }
        check("a build error overlay going away is reported as cleared", harness.details(.buildError, since: mark) == [""], harness.details(.buildError, since: mark).joined(separator: "|"))
        mark = harness.events.count
        _ = await harness.js("""
            const portal = document.body.appendChild(document.createElement('nextjs-portal'));
            portal.attachShadow({ mode: 'open' });
            window.nextDialog = function (label) {
              portal.shadowRoot.innerHTML = label ? '<div data-nextjs-dialog><span id="nextjs__container_errors_label">' + label
                + '</span><p>[fx] rates unavailable in client-web-app: marketplace unreachable</p></div>' : '';
            };
            window.nextDialog('Console Error');
            return true;
            """)
        await harness.settle(0.35)
        _ = await harness.js("window.nextDialog('Runtime TypeError'); return true;")
        await harness.settle(0.35)
        check("a Next.js console or runtime error is not a build error", harness.details(.buildError, since: mark).isEmpty, harness.details(.buildError, since: mark).joined(separator: "|"))
        _ = await harness.js("window.nextDialog('Build Error'); return true;")
        await harness.waitUntil(3.0) { harness.details(.buildError, since: mark).count >= 1 }
        _ = await harness.js("window.nextDialog(''); return true;")
        await harness.waitUntil(3.0) { harness.details(.buildError, since: mark).count >= 2 }
        _ = await harness.js("window.nextDialog('Build Error'); return true;")
        await harness.waitUntil(3.0) { harness.details(.buildError, since: mark).count >= 3 }
        let next = harness.details(.buildError, since: mark)
        check("a Next.js build error is reported, cleared when its dialog closes, and reported again when it returns",
              next.count == 3 && next[0].hasPrefix("Next.js: Build Error") && next[1].isEmpty && next[2] == next[0], next.joined(separator: "|"))
        _ = await harness.js("document.querySelector('nextjs-portal').remove(); return true;")
        await harness.waitUntil(3.0) { harness.details(.buildError, since: mark).count >= 4 }
    }
}
