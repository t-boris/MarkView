import AppKit
import Foundation
import XCTest
@testable import MarkView

/// A user-owned application that a player attaches to and leaves running.
extension ManualNativeQAHostTests {
    /// A user-owned single-instance application remains alive after a QA player attaches and closes.
    func liveAttached(fixture: URL, identifier: String, singleInstance: Bool) async {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        let userApp: NSRunningApplication
        do { userApp = try await NSWorkspace.shared.openApplication(at: fixture, configuration: config) }
        catch { check("attached: start fixture (\(error.localizedDescription))", false); return }
        let request = QADriverRequest(actor: nil, app: QAApp(id: "demo", name: "Demo"), address: identifier, login: nil, startupPolicy: .attach)
        let player = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: false, launchTimeout: 15))
        do {
            try await player.open(identifier)
            let observed = try await player.observe()
            check("attached: reads the already-running application's window", observed.title == "QA Native Demo")
            if singleInstance { await checkNoOtherPlayerShares(userApp, request: request, identifier: identifier) }
            await player.close()
            check("attached: closing QA leaves the user's process running", !userApp.isTerminated)
            await player.close()
            check("attached: closing twice leaves the user's process running", !userApp.isTerminated)
            await checkDiscoveryRecovers(userApp, request: request, identifier: identifier)
            let factory = QANativeDriverFactory(config: .init(bringToFront: false, launchTimeout: 15))
            await checkRetainedSessions(userApp, request: request, factory: factory, identifier: identifier)
            if singleInstance {
                await checkRunnerOnTheAttachedProcess(userApp, request: request, factory: factory, identifier: identifier)
            }
        } catch { check("attached: player connects (\(error.localizedDescription))", false); await player.close() }
        userApp.terminate()
        for _ in 0..<40 where !userApp.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
        if !userApp.isTerminated { userApp.forceTerminate() }
    }

    private func checkNoOtherPlayerShares(_ userApp: NSRunningApplication, request: QADriverRequest, identifier: String) async {
        let second = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: false))
        var rejected = false
        do { try await second.open(identifier) } catch { rejected = error.localizedDescription.contains("another QA player") }
        await second.close()
        check("attached: another player cannot share the same process", rejected && !userApp.isTerminated)
    }

    private func checkDiscoveryRecovers(_ userApp: NSRunningApplication, request: QADriverRequest, identifier: String) async {
        var discoveryCalls = 0
        var recoveringConfig = QANativeActor.Config(bringToFront: false, launchTimeout: 15)
        // The fixture deliberately withholds two discoveries. Allow time for both retries
        // even when the hosted runner delays a scheduled task beyond the normal grace.
        recoveringConfig.discoveryGrace = 5
        recoveringConfig.discoverApplications = { requested in
            discoveryCalls += 1
            return requested == identifier && discoveryCalls > 2 ? [userApp] : []
        }
        let recovering = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: recoveringConfig)
        do {
            try await recovering.open(identifier)
            let identity = await recovering.sessionIdentity()
            check("attached: transient discovery recovers the exact existing PID", discoveryCalls == 3 && identity?.contains("PID \(userApp.processIdentifier)") == true)
        } catch { check("attached: transient discovery recovers after \(discoveryCalls) calls (\(error.localizedDescription))", false) }
        await recovering.close()
        check("attached: discovery recovery never ends the user's app", !userApp.isTerminated)
    }

    private func checkRetainedSessions(_ userApp: NSRunningApplication, request: QADriverRequest, factory: QANativeDriverFactory, identifier: String) async {
        let sessions = QARunSessions()
        do {
            let first = try await sessions.session(key: "same-player", request: request, factory: factory)
            let second = try await sessions.session(key: "same-player", request: request, factory: factory)
            check("attached: retained session reuses the same driver and process", first === second && NSRunningApplication.runningApplications(withBundleIdentifier: identifier).count == 1)
            await sessions.close()
            check("attached: releasing retained sessions preserves the user's process", !userApp.isTerminated)
        } catch { check("attached: retained session connects (\(error.localizedDescription); pid \(userApp.processIdentifier), terminated \(userApp.isTerminated), running \(NSRunningApplication.runningApplications(withBundleIdentifier: identifier).map(\.processIdentifier)))", false); await sessions.close() }
    }
}
