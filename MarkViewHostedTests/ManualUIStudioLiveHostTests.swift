// Manual check against the real assistant (not part of the automatic checks): opens a copy of an application in a real UI Studio
// session, lets Studio repair what it can by itself (REQ-020) or prepare the main screens (REQ-021), or review the environment (DEC-015), and prints what happened, how long
// it took and what the assistant cost. Run by tools/tests/ui-studio-live-run.sh on a COPY of the project.
import AppKit
import Foundation
import XCTest
@testable import MarkView

final class LiveTotals: @unchecked Sendable {
    var calls = 0
    var cost = 0.0
}

@MainActor final class LiveWindowServices: StudioWindowServices {
    let totals: LiveTotals
    init(totals: LiveTotals) { self.totals = totals }
    func studioRecordUsage(_ input: Int, _ output: Int, _ cost: Double) {
        totals.calls += 1
        totals.cost += cost
    }
}

/// This class is excluded from the automatic host suite and requires explicit manual opt-in.
@MainActor
final class ManualUIStudioLiveHostTests: XCTestCase {
    func testManualUIStudio() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MARKVIEW_MANUAL_STUDIO"] == "1" else { throw XCTSkip("Manual UI Studio is not enabled.") }
        let js = try XCTUnwrap(env["MARKVIEW_MANUAL_STUDIO_JS"])
        let folderPath = try XCTUnwrap(env["MARKVIEW_MANUAL_STUDIO_PROJECT"])
        let mode = try XCTUnwrap(env["MARKVIEW_MANUAL_STUDIO_MODE"])
        let scenarioName = env["MARKVIEW_MANUAL_STUDIO_SCENARIO"]
        AIAssistantRunner.setTestRunner { request, delta, activity in
            try await CLICompletion.run(request, onDelta: delta, onActivity: activity)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        Self.useStudioRuntime(URL(fileURLWithPath: js))
        let folder = URL(fileURLWithPath: folderPath).resolvingSymlinksInPath()
        guard let target = WebAppPreview.targets(root: folder).first else {
            print("No web application target in \(folder.path)")
            XCTFail("Manual UI Studio could not continue")
            return
        }
        print("Target: \(target.label) `\(target.command)` ports \(target.ports) electron \(target.isElectron)")
        let totals = LiveTotals()
        let started = Date()
        let session = StudioSession(root: folder)
        let window = Self.hiddenWindow(for: session)
        let windowServices = LiveWindowServices(totals: totals)
        session.windowServices = windowServices
        let run = LiveStudioRun(session: session, totals: totals, started: started)
        await run.open(target)

        if let scenarioName {
            guard await run.activate(scenarioName) else {
                XCTFail("Manual UI Studio could not continue")
                return
            }
        }

        switch mode {
        case "repair": await run.repairByItself()
        case "screens": await run.prepareScreens()
        case "load": await run.reportLoad()
        case "review": await run.reviewEnvironment()
        default:
            print("unknown mode \(mode)")
        }
        print("[\(run.elapsed())] assistant calls: \(totals.calls), cost $\(String(format: "%.2f", totals.cost))")
        await session.close()
        withExtendedLifetime((windowServices, window)) {}
    }

    private static func useStudioRuntime(_ folder: URL) {
        StudioSession.runtimeFolder = folder
        StudioSession.nodePreloadURL = folder.appendingPathComponent("markview-ui-studio-node.cjs")
        // The launcher that serves an Electron app's renderer without Electron, as the app bundle has it.
        WebAppPreview.webOnlyLauncher = folder.appendingPathComponent("markview-web-only.mjs")
    }

    private static func hiddenWindow(for session: StudioSession) -> NSWindow {
        // The page is in a window nobody can see, as in the app: the assistant's requests start with a picture of the page.
        let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1100, height: 860), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = StudioPreviewScrollView(webView: session.webView)
        host.frame = window.contentView!.bounds
        host.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(host)
        host.viewport = CGSize(width: session.viewport.width, height: session.viewport.height)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        return window
    }
}
