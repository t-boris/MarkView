import Foundation
import XCTest
@testable import MarkView

/// Manual remote-provider check: it never connects to a relay without an explicit opt-in.
final class ManualRemoteProviderHostTests: XCTestCase {
    func testManualRemoteProvider() async throws {
        guard ProcessInfo.processInfo.environment["MARKVIEW_MANUAL_REMOTE_PROVIDER"] == "1" else {
            throw XCTSkip("Manual remote provider is not enabled.")
        }
        try await Self.check()
    }

    private static func check() async throws {
        let parameters = try ManualRemoteParameters.fromEnvironment()
        let fixture = try ManualRemoteFixture.prepare(naturalEdit: parameters.naturalEdit)
        let session = try await ManualRemoteSession.start(parameters: parameters, workRoot: fixture.workRoot)
        defer { session.bridge.stop() }
        do {
            let context = await session.workspace.describe()
            let live = ManualRemoteLiveCheck(parameters: parameters, fixture: fixture, session: session, context: context)
            if parameters.naturalEdit {
                try await live.checkNaturalEdit()
                await session.shutDown()
                print("Fixture: \(fixture.root.path)")
                return
            }
            try await live.checkWorkComputerTools()
            try await live.checkConversationContinues()
            await session.shutDown()
            print("Fixture: \(fixture.root.path)")
        } catch {
            await session.shutDown()
            print("Failed fixture preserved: \(fixture.root.path)")
            throw error
        }
    }
}
