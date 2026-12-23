import AppKit
import Foundation
import XCTest
@testable import MarkView

/// Runs only after the manual wrapper explicitly opts in. Never exercises an existing app automatically.
@MainActor
final class ManualNativeQAHostTests: XCTestCase {
    func check(_ name: String, _ condition: Bool) {
        XCTAssertTrue(condition, name)
    }

    /// The reference of the first line that holds `part`.
    func ref(_ observation: QAObservation?, _ part: String) -> String? {
        guard let line = observation?.snapshot.components(separatedBy: "\n").first(where: { $0.contains(part) }),
        let open = line.range(of: "[e"), let close = line.range(of: "]", range: open.upperBound..<line.endIndex) else { return nil }
        return String(line[line.index(after: open.lowerBound)..<close.lowerBound])
    }

    func testManualNativeQA() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MARKVIEW_MANUAL_NATIVE_QA"] == "1" else { throw XCTSkip("Manual native QA is not enabled.") }
        runQANativeBehaviorChecks(check: check)
        let fixturePath = environment["MARKVIEW_NATIVE_FIXTURE"] ?? ""
        let singlePath = environment["MARKVIEW_NATIVE_SINGLE_FIXTURE"] ?? ""
        if !fixturePath.isEmpty {
            await runFixtureChecks(fixture: URL(fileURLWithPath: fixturePath), singlePath: singlePath)
        } else {
            print("skip live: no fixture application given")
        }

        // Optional read-only, one-step consumer run. No input actions or tickets are created.
        if let identifier = ProcessInfo.processInfo.environment["QA_NATIVE_EXISTING_RUN"] {
            await checkReadOnlyConsumerRun(identifier)
        }

        // Read-only diagnosis of an already running consumer. It never launches or closes it.
        if let identifier = ProcessInfo.processInfo.environment["QA_NATIVE_EXISTING_BUNDLE"] {
            await diagnoseExistingConsumer(identifier)
        }
    }

    private func runFixtureChecks(fixture: URL, singlePath: String) async {
        await live(fixture: fixture)
        guard QANativePermissions.current == .granted else { return }
        await liveTwoPlayers()
        await liveDense(fixture: fixture, rows: 16)
        await liveDense(fixture: fixture, rows: 96)
        await liveAttached(fixture: fixture, identifier: "com.markview.qa-native-demo", singleInstance: false)
        if !singlePath.isEmpty {
            await liveAttached(fixture: URL(fileURLWithPath: singlePath), identifier: "com.markview.qa-native-single", singleInstance: true)
        }
    }
}
