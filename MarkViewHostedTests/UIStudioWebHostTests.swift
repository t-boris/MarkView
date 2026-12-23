// UI Studio page runtime in a real WKWebView: requests answered by the simulator through the validated bridge, the seeded
// clock and random numbers, select mode that does not run the element's action, zoom that keeps the page's viewport and
// maps clicks correctly, replayed steps, and the build error overlay report.
// Compiled with the UI Studio models by tools/tests/ui-studio-web-tests.sh; it runs a windowed WebKit page.
import AppKit
import WebKit
import XCTest

@testable import MarkView

@MainActor
private func runUIStudioWebHarness() async {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("MarkView/Resources/Editor/js")
    guard let source = StudioRuntime.source(in: url) else { XCTFail("UI Studio runtime source is missing"); return }
    uiStudioWebWatchdog.reached("Open a window and load the page")
    let harness = UIStudioWebHarness(source: source)
    defer { harness.close() }
    await harness.load(uiStudioHarnessPage)
    await harness.settle()

    await StudioPageRuntimeChecks.requests(harness)
    await StudioPageRuntimeChecks.loggedErrors(harness)
    await StudioPageRuntimeChecks.rejections(harness)
    await StudioPageRuntimeChecks.reproducibleConditions(harness)
    await StudioInteractionChecks.zoomAndInteract(harness)
    let selection = await StudioInteractionChecks.selectMode(harness)
    await StudioInteractionChecks.selectionBoxes(harness, picked: selection.picked, since: selection.mark)
    await StudioInteractionChecks.canvas(harness)
    await StudioInteractionChecks.scrolledPage(harness)
    await StudioInteractionChecks.replay(harness)
    await StudioInteractionChecks.buildErrorOverlay(harness)
    await StudioInteractionChecks.nextIssues(harness)

    await StudioBrowserFeatureChecks.run(harness)
    await StudioRealtimeChecks.run(harness)
    // The previous page can still report its old-generation idle event while a new
    // simulator is installed. Use a fresh page so IPC validation covers only IPC traffic.
    let ipcHarness = UIStudioWebHarness(source: source)
    defer { ipcHarness.close() }
    await StudioIPCChecks.run(ipcHarness)

    await StudioConnectionChecks.earlierGeneration(harness)
    let identifier = "markview-ui-studio-harness-" + UUID().uuidString
    defer { StudioConnectionPolicy.remove(identifier: identifier) }
    await StudioConnectionChecks.connectionPolicy(harness, identifier: identifier)

    await StudioStandInChecks.run(source: source)
}

/// What the preview lets through: messages of the current generation and allowed addresses.
enum StudioConnectionChecks: StudioWebChecks {
    /// The application connection policy as a WebKit content rule list (REQ-006): it compiles, blocks other origins before
    /// any network access and lets the development server and explicitly allowed addresses through.
    @MainActor
    static func connectionPolicy(_ harness: UIStudioWebHarness, identifier: String) async {
        watchdog.reached("The application connection policy as a WebKit content rule list")
        let allowed = ["https://fonts.googleapis.com/*", "https://*.example.net/*"]
        let json = StudioConnectionPolicy.ruleListJSON(appOrigin: harness.origin, allowed: allowed)
        let list = await StudioConnectionPolicy.compile(identifier: identifier, json: json)
        check("the connection policy compiles as a content rule list", list != nil, json)
        check("DEC-011 pictures of any address pass; documents, scripts and data of other origins stay blocked",
              json.contains(#""resource-type":["image"]"#) && json.components(separatedBy: "resource-type").count == 2, json)
        if let list {
            harness.webView.configuration.userContentController.add(list)
            harness.webView.configuration.userContentController.removeAllUserScripts()
            let blockedCode = 104 // WebKitErrorFrameLoadBlockedByContentBlocker
            let other = await harness.navigate("https://example.org/")
            check("another origin is blocked by the policy", other?.domain == "WebKitErrorDomain" && other?.code == blockedCode,
                  "\(other?.domain ?? "loaded") \(other?.code ?? 0)")
            let subdomainOfAllowed = await harness.navigate("https://api.example.net/")
            check("a subdomain of an allowed wildcard is not blocked", subdomainOfAllowed?.code != blockedCode,
                  "\(subdomainOfAllowed?.domain ?? "loaded") \(subdomainOfAllowed?.code ?? 0)")
            let lookalike = await harness.navigate("https://example.net.attacker.org/")
            check("a look-alike host is blocked", lookalike?.code == blockedCode, "\(lookalike?.domain ?? "loaded") \(lookalike?.code ?? 0)")
            let server = await harness.navigate("http://127.0.0.1:5173/")
            check("the development server is not blocked", server?.code != blockedCode, "\(server?.domain ?? "loaded") \(server?.code ?? 0)")
            let otherPort = await harness.navigate("http://localhost:5174/")
            check("another local port is blocked", otherPort?.code == blockedCode, "\(otherPort?.domain ?? "loaded") \(otherPort?.code ?? 0)")
        }
    }

    @MainActor
    static func earlierGeneration(_ harness: UIStudioWebHarness) async {
        // Messages of an earlier generation are rejected after Reset (SIM-10).
        watchdog.reached("Messages of an earlier generation are rejected after Reset")
        harness.simulator.reset()
        _ = await harness.js("try { await fetch('/api/items'); } catch (e) {} return true;")
        await harness.settle()
        check("a message of the previous generation is rejected", harness.rejected.contains { $0.contains("earlier generation") },
              harness.rejected.joined(separator: "; "))
    }
}

final class UIStudioWebHostTests: XCTestCase {
    @MainActor func testUIStudioWebRuntime() async {
        _ = NSApplication.shared
        uiStudioWebWatchdog.start(seconds: 240)
        defer { uiStudioWebWatchdog.stop() }
        await runUIStudioWebHarness()
    }
}
