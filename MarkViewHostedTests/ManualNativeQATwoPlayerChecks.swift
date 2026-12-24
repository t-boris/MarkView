import AppKit
import Foundation
import XCTest
@testable import MarkView

extension ManualNativeQAHostTests {
    /// Two players of one scenario use the same application (DEC-012): each gets an instance of its own, with a state of its own, and they act in
    /// turns; closing one leaves the other running.
    @MainActor
    func liveTwoPlayers() async {
        let identifier = "com.markview.qa-native-demo"
        let request = QADriverRequest(actor: nil, app: QAApp(id: "demo", name: "Demo"), address: identifier, login: nil)
        let ann = QANativeActor(request: request, credentials: QACredentials(username: "Ann", password: "secret"), config: .init(bringToFront: false, launchTimeout: 15))
        let bob = QANativeActor(request: request, credentials: QACredentials(username: "Bob", password: "secret"), config: .init(bringToFront: false, launchTimeout: 15))
        func signIn(_ player: QANativeActor) async -> QAObservation? {
            guard let first = try? await player.observe(), let name = ref(first, "text field \"Name\""), let password = ref(first, "text field \"Password\""),
            let button = ref(first, "button \"Sign in\"") else { return nil }
            _ = try? await player.perform(QAAction(kind: .fill, ref: name, text: "{{username}}"))
            _ = try? await player.perform(QAAction(kind: .fill, ref: password, text: "{{password}}"))
            _ = try? await player.perform(QAAction(kind: .click, ref: button))
            return try? await player.observe()
        }
        do {
            try await ann.open(identifier)
            try await bob.open(identifier)
        } catch {
            check("live two players: both are launched (\(error.localizedDescription))", false)
            await ann.close()
            await bob.close()
            return
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        check("live two players: two instances of the same application run, one per player", running.count == 2 && Set(running.map(\.processIdentifier)).count == 2)
        let attachRequest = QADriverRequest(actor: nil, app: QAApp(id: "demo", name: "Demo"), address: identifier, login: nil, startupPolicy: .attach)
        let ambiguous = QANativeActor(request: attachRequest, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: false))
        var rejectedAmbiguity = false
        do { try await ambiguous.open(identifier) } catch { rejectedAmbiguity = error.localizedDescription.contains("More than one") }
        await ambiguous.close()
        check("attach: multiple running instances are rejected without closing either", rejectedAmbiguity && NSRunningApplication.runningApplications(withBundleIdentifier: identifier).count == 2)
        let annSignedIn = await signIn(ann)
        check("live two players: the first player signs in", annSignedIn?.snapshot.contains("text \"Signed in as Ann\"") == true)
        let bobBefore = try? await bob.observe()
        check("live two players: the second player's instance is untouched by it", bobBefore?.snapshot.contains("text \"Not signed in\"") == true)
        let bobSignedIn = await signIn(bob)
        check("live two players: the second player signs in as someone else", bobSignedIn?.snapshot.contains("text \"Signed in as Bob\"") == true)
        let annAfter = try? await ann.observe()
        check("live two players: the first player's instance still says its own name", annAfter?.snapshot.contains("text \"Signed in as Ann\"") == true && annAfter?.snapshot.contains("Bob") == false)
        await ann.close()
        var remaining = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        for _ in 0..<40 where remaining.count != 1 { try? await Task.sleep(nanoseconds: 100_000_000); remaining = NSRunningApplication.runningApplications(withBundleIdentifier: identifier) }
        check("live two players: closing one player ends only its instance", remaining.count == 1)
        let bobKept = try? await bob.observe()
        check("live two players: the other player carries on", bobKept?.snapshot.contains("text \"Signed in as Bob\"") == true)
        await bob.close()
        var none = false
        for _ in 0..<40 where !none { none = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty; if !none { try? await Task.sleep(nanoseconds: 100_000_000) } }
        check("live two players: nothing is left running", none)
    }
}
