import AppKit
import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import MarkView

/// Runs only after the manual wrapper explicitly opts in. Never exercises an existing app automatically.
@MainActor
final class ManualNativeQAHostTests: XCTestCase {
    private func check(_ name: String, _ condition: Bool) {
        XCTAssertTrue(condition, name)
    }


// MARK: - Live: the fixture application, driven by a real player

/// The reference of the first line that holds `part`.
func ref(_ observation: QAObservation?, _ part: String) -> String? {
    guard let line = observation?.snapshot.components(separatedBy: "\n").first(where: { $0.contains(part) }),
          let open = line.range(of: "[e"), let close = line.range(of: "]", range: open.upperBound..<line.endIndex) else { return nil }
    return String(line[line.index(after: open.lowerBound)..<close.lowerBound])
}

@MainActor
func live(fixture: URL) async {
    let started = Date()
    guard QANativePermissions.current == .granted else {
        print("skip live: this process has no \(QANativePermissions.current.missing.map { $0 == .accessibility ? "Accessibility" : "Screen Recording" }.joined(separator: " and ")) permission")
        return
    }
    let identifier = "com.markview.qa-native-demo"
    func request(_ address: String) -> QADriverRequest { QADriverRequest(actor: nil, app: QAApp(id: "demo", name: "Demo"), address: address, login: nil) }
    let password = "secret"   // the fixture's own default: a made-up one, and never the Keychain
    let credentials = QACredentials(username: "Tester", password: password)

    // A launch that cannot happen is an error, and nothing is started.
    let missing = QANativeActor(request: request("com.markview.qa-native-demo.missing"), credentials: credentials, config: .init(bringToFront: false))
    var notInstalled = false
    do { try await missing.open("com.markview.qa-native-demo.missing") } catch QANativeError.notInstalled { notInstalled = true } catch {}
    check("live: an application that is not installed is an error", notInstalled)
    check("live: nothing was launched for it", NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty)

    let attachMissing = QANativeActor(request: QADriverRequest(actor: nil, app: QAApp(id: "demo", name: "Demo"), address: identifier, login: nil, startupPolicy: .attach), credentials: credentials, config: .init(bringToFront: false))
    var missingBlocked = false
    do { try await attachMissing.open(identifier) } catch { missingBlocked = error.localizedDescription.contains("Open") }
    await attachMissing.close()
    check("attach: missing process is blocked without launch", missingBlocked && NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty)

    let player = QANativeActor(request: request(identifier), credentials: credentials, config: .init(bringToFront: false, launchTimeout: 15))
    do {
        let opening = Date()
        try await player.open(identifier)
        check("live: the application is launched and shows its window (\(String(format: "%.1f", Date().timeIntervalSince(opening))) s)", true)
    } catch {
        check("live: the application is launched (\(error.localizedDescription))", false)
        await player.close()
        return
    }
    let processes = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    check("live: one instance of its own is running", processes.count == 1)
    guard let launched = processes.first else { await player.close(); return }

    func look() async -> QAObservation? { try? await player.observe() }
    func act(_ action: QAAction) async -> String? { try? await player.perform(action) }
    func has(_ observation: QAObservation?, _ part: String) -> Bool { observation?.snapshot.contains(part) == true }

    guard let first = await look() else { check("live: the window can be read", false); await player.close(); return }
    check("live: the window is read", first.title == "QA Native Demo" && first.address == "app://\(identifier)/QA%20Native%20Demo")
    check("live: the form is shown with names and values", has(first, "text field \"Name\"") && has(first, "(secure field, value hidden)") && has(first, "pop-up \"Role\" = \"Viewer\"")
          && has(first, "checkbox \"Remember me\" (unchecked)") && has(first, "button \"Sign in\"") && has(first, "text \"Not signed in\"") && has(first, "text area \"Notes\""))
    check("live: the menu bar is listed, the Apple menu is not", has(first, "] File > Reset") && has(first, "] Edit > Select All") && !has(first, "Apple >") && !has(first, "Recent Items"))
    check("live: the system's window buttons are named", has(first, "button \"Close\"") && has(first, "button \"Zoom\""))

    guard let nameRef = ref(first, "text field \"Name\""), let passwordRef = ref(first, "text field \"Password\""), let signInRef = ref(first, "button \"Sign in\"") else {
        check("live: the references of the form were found", false)
        await player.close()
        return
    }
    var secureInspection = ""
    do { _ = try await player.perform(QAAction(kind: .inspect, ref: passwordRef)) }
    catch { secureInspection = error.localizedDescription }
    check("live: inspection refuses a secure field without exposing its value", secureInspection.contains("not a field") && !secureInspection.contains("hunter2"))
    var staleInspection = ""
    do { _ = try await player.perform(QAAction(kind: .inspect, ref: "e9999")) }
    catch { staleInspection = error.localizedDescription }
    check("live: inspection refuses a reference absent from the current snapshot", staleInspection.contains("not an element"))
    let clickMark = await player.inputMark(for: QAAction(kind: .click, ref: signInRef))
    let fieldMark = await player.inputMark(for: QAAction(kind: .fill, ref: nameRef, text: "{{password}}"))
    check("live: input markers locate the native control and field", clickMark.target != nil && fieldMark.target != nil && clickMark.target != fieldMark.target)
    check("live: marker labels do not repeat typed values", fieldMark.label == "Type text")
    // A wrong password first, typed as plain text; then the real one through the placeholder.
    let filled = await act(QAAction(kind: .fill, ref: nameRef, text: "{{username}}"))
    check("live: a text field is filled with the player's user name", filled?.hasPrefix("Typed into text field \"Name\"") == true)
    _ = await act(QAAction(kind: .fill, ref: passwordRef, text: "not-the-password"))
    _ = await act(QAAction(kind: .click, ref: signInRef))
    let wrong = await look()
    check("live: a wrong password is refused by the application", has(wrong, "text \"Wrong password\"") && has(wrong, "text field \"Name\" = \"Tester\""))
    let typed = await act(QAAction(kind: .fill, ref: passwordRef, text: "{{password}}"))
    let pressed = await act(QAAction(kind: .click, ref: signInRef))
    let signedIn = await look()
    check("live: the password placeholder is filled by the player and signs in", has(signedIn, "text \"Signed in as Tester\"") && has(signedIn, "(secure field, value hidden)"))
    check("live: what the player answers never repeats the password", [filled, typed, pressed].allSatisfy { $0 != nil && !$0!.contains(password) } && typed?.contains("Typed into") == true && pressed?.hasPrefix("Pressed button") == true)
    check("live: no look shows the password", !(signedIn?.snapshot.contains(password) ?? true) && signedIn?.address.contains(password) == false)

    // A key reaches the application: cmd+r is File > Reset, so the form is cleared.
    let keyed = await act(QAAction(kind: .key, text: "cmd+r"))
    let afterKey = await look()
    check("live: a key shortcut is pressed in the application", keyed == "Pressed cmd+r" && has(afterKey, "text \"Not signed in\"") && has(afterKey, "text field \"Name\"") && !has(afterKey, "= \"Tester\""))

    // The password never gets to the assistant, even when the page shows it.
    if let again = ref(afterKey, "text field \"Name\"") {
        _ = await act(QAAction(kind: .fill, ref: again, text: "{{password}}"))
        let shown = await look()
        check("live: a password that the page shows is scrubbed from the look", has(shown, "text field \"Name\" = \"" + QACredentials.mask + "\"") && !has(shown, password))
    }

    // A pop-up and a checkbox.
    let current = (await look()) ?? first
    if let roleRef = ref(current, "pop-up \"Role\""), let rememberRef = ref(current, "checkbox \"Remember me\"") {
        let chose = await act(QAAction(kind: .select, ref: roleRef, text: "editor"))
        let editor = await look()
        check("live: a pop-up item is chosen by its title, ignoring case", chose?.hasPrefix("Chose Editor") == true && has(editor, "pop-up \"Role\" = \"Editor\""))
        _ = await act(QAAction(kind: .select, ref: ref(editor, "pop-up \"Role\"") ?? roleRef, text: "dmi"))
        check("live: a part of the title will do", has(await look(), "pop-up \"Role\" = \"Admin\""))
        var refused = ""
        do { _ = try await player.perform(QAAction(kind: .select, ref: ref(await look(), "pop-up \"Role\"") ?? roleRef, text: "Owner")) } catch { refused = error.localizedDescription }
        check("live: a choice that does not exist lists the choices", refused.contains("The choices are: Viewer, Editor, Admin"))
        _ = await act(QAAction(kind: .click, ref: ref(await look(), "checkbox \"Remember me\"") ?? rememberRef))
        check("live: a checkbox is pressed", has(await look(), "checkbox \"Remember me\" (checked)"))
    } else {
        check("live: the pop-up and the checkbox were found", false)
    }

    // The menu entry.
    if let resetRef = ref((await look()) ?? first, "] File > Reset") {
        let reset = await act(QAAction(kind: .click, ref: resetRef))
        let afterMenu = await look()
        check("live: a menu entry is pressed", reset?.hasPrefix("Pressed menu item \"File > Reset\"") == true && has(afterMenu, "text \"Not signed in\"") && has(afterMenu, "pop-up \"Role\" = \"Viewer\"")
              && has(afterMenu, "checkbox \"Remember me\" (unchecked)"))
    } else {
        check("live: the menu entry was found", false)
    }

    // The picture, the measures and scrolling.
    let before = await player.screenshot()
    var size = (0, 0)
    if let before, let source = CGImageSourceCreateWithData(before as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) { size = (image.width, image.height) }
    check("live: a picture of the window is a PNG of plausible size", before != nil && before!.starts(with: [0x89, 0x50, 0x4E, 0x47]) && (300...800).contains(size.0) && (240...700).contains(size.1) && before!.count > 2000)
    let evidence = await player.measure()
    check("live: the window is measured and clean", evidence != nil && evidence!.isClean)
    let down = await act(QAAction(kind: .scroll, direction: "down"))
    try? await Task.sleep(nanoseconds: 700_000_000)
    let scrolled = await player.screenshot()
    check("live: the notes scroll down and the picture shows it", down?.hasPrefix("Scrolled down") == true && scrolled != nil && scrolled != before)
    let up = await act(QAAction(kind: .scroll, direction: "up"))
    check("live: and up", up?.hasPrefix("Scrolled up") == true)
    let top = await act(QAAction(kind: .scroll, direction: "up"))
    check("live: at the top it says so", top == "The view is already at the top.")

    // What a native application cannot do.
    var refusals: [String] = []
    for action in [QAAction(kind: .navigate, url: "https://example.com"), QAAction(kind: .http, url: "/x", method: "GET")] {
        do { _ = try await player.perform(action) } catch { refusals.append(error.localizedDescription) }
    }
    check("live: navigate and http are not available", refusals.count == 2 && refusals.allSatisfy { $0.hasSuffix("is not available for a native application.") })
    var armed = true
    do { try await player.arm(QAFault(urlPattern: "/x", mode: .fail)) } catch { armed = false }
    let hits = await player.faultHits()
    check("live: a network fault cannot be armed, and none is ever met", !armed && hits == 0)
    var unknown = ""
    do { _ = try await player.perform(QAAction(kind: .click, ref: "e9999")) } catch { unknown = error.localizedDescription }
    check("live: a reference that is not on the screen is an error", unknown.contains("not an element"))
    var notAKey = ""
    do { _ = try await player.perform(QAAction(kind: .key, text: "cmd+nokey")) } catch { notAKey = error.localizedDescription }
    check("live: a key that does not exist is an error", notAKey.contains("is not a key"))
    let waited = await act(QAAction(kind: .wait, amount: 50))
    check("live: waiting waits", waited == "Waited 50 ms")

    // The player never took the focus, and closing ends exactly its own process.
    check("live: the application was never brought to the front", !launched.isActive)
    await player.close()
    var gone = false
    for _ in 0..<40 where !gone { gone = launched.isTerminated; if !gone { try? await Task.sleep(nanoseconds: 100_000_000) } }
    check("live: closing ends the process", gone && NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty)
    var afterClose = ""
    do { _ = try await player.observe() } catch { afterClose = error.localizedDescription }
    let pictureAfterClose = await player.screenshot()
    check("live: a closed player answers that it is not open, and has no picture", afterClose == QANativeError.notOpen.errorDescription && pictureAfterClose == nil)
    await player.close()
    check("live: closing twice is harmless", true)
    print(String(format: "live part took %.1f s", Date().timeIntervalSince(started)))
}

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

final class NativeFixtureAssistant: QAAssistant {
    func decide(system: String, prompt: String, schema: [String: Any], isolation: isolated (any Actor)?) async throws -> Any? {
        ["move": "done", "narration": "Observed fixture.", "action": ["kind": "none"], "reason": "", "blockReason": ""] as [String: Any]
    }
}

final class NativeStopAssistant: QAAssistant {
    let control: QARunControl
    init(_ control: QARunControl) { self.control = control }
    func decide(system: String, prompt: String, schema: [String: Any], isolation: isolated (any Actor)?) async throws -> Any? {
        control.stop()
        return ["move": "done", "narration": "Stopped.", "action": ["kind": "none"], "reason": "", "blockReason": ""] as [String: Any]
    }
}

final class NativeFailAssistant: QAAssistant {
    func decide(system: String, prompt: String, schema: [String: Any], isolation: isolated (any Actor)?) async throws -> Any? {
        throw NSError(domain: "Fixture", code: 1)
    }
}

final class NativeReadOnlyAssistant: QAAssistant {
    let identifier: String
    init(_ identifier: String) { self.identifier = identifier }
    func decide(system: String, prompt: String, schema: [String: Any], isolation: isolated (any Actor)?) async throws -> Any? {
        guard prompt.contains(identifier) else { throw NSError(domain: "Missing application observation", code: 1) }
        return ["move": "done", "narration": "The running application was observed.", "action": ["kind": "none"], "reason": "", "blockReason": ""] as [String: Any]
    }
}

/// A user-owned single-instance application remains alive after a QA player attaches and closes.
@MainActor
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
        if singleInstance {
            let second = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: false))
            var rejected = false
            do { try await second.open(identifier) } catch { rejected = error.localizedDescription.contains("another QA player") }
            await second.close()
            check("attached: another player cannot share the same process", rejected && !userApp.isTerminated)
        }
        await player.close()
        check("attached: closing QA leaves the user's process running", !userApp.isTerminated)
        await player.close()
        check("attached: closing twice leaves the user's process running", !userApp.isTerminated)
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
        let sessions = QARunSessions()
        let factory = QANativeDriverFactory(config: .init(bringToFront: false, launchTimeout: 15))
        do {
            let first = try await sessions.session(key: "same-player", request: request, factory: factory)
            let second = try await sessions.session(key: "same-player", request: request, factory: factory)
            check("attached: retained session reuses the same driver and process", first === second && NSRunningApplication.runningApplications(withBundleIdentifier: identifier).count == 1)
            await sessions.close()
            check("attached: releasing retained sessions preserves the user's process", !userApp.isTerminated)
        } catch { check("attached: retained session connects (\(error.localizedDescription); pid \(userApp.processIdentifier), terminated \(userApp.isTerminated), running \(NSRunningApplication.runningApplications(withBundleIdentifier: identifier).map(\.processIdentifier)))", false); await sessions.close() }
        if singleInstance {
            let now = Date()
            var scenario = QAScenario(id: "native-attach-test", title: "Native fixture", goal: "Observe the fixture", appKind: .nativeMacOS,
                apps: [QAApp(id: "demo", name: "Demo")],
                targets: [QATarget(id: "local", kind: .local, name: "Local", locations: ["demo": QALocation(application: QAApplication(bundleIdentifier: identifier, name: "Demo", startupPolicy: .attach))])],
                actors: [QAActor(id: "player", name: "Player")],
                nodes: [QANode(id: "s", kind: .check, title: "Observe", detail: "The fixture is visible"), QANode(id: "a", kind: .check, title: "First", detail: "The fixture is visible"), QANode(id: "b", kind: .check, title: "Second", detail: "The fixture is visible")],
                edges: [QAEdge(from: "s", to: "a"), QAEdge(from: "s", to: "b")], start: "s", created: now, updated: now)
            scenario.baseline = QACondition(kind: .state, establish: "Observe the fixture", verify: "The fixture is visible")
            scenario.selectAllBranches()
            let plan = QAPlanner.make(scenario, targetID: "local", savedLogins: [])
            var gate = QAGate(plan: plan)
            let approved = gate.approve(acknowledgedProduction: false)
            let runSessions = QARunSessions()
            var options = QARunner.Config(); options.keepSessions = true; options.captureFrames = false; options.captureInputs = false; options.measureScreens = false
            let runner = QARunner(job: QARunJob(id: "attach-fixture", scenario: scenario, plan: plan, gate: gate), services: QARunServices(factory: factory, assistant: NativeFixtureAssistant(), confirm: { _ in false }), config: options, sessions: runSessions)
            let record = await runner.run()
            if !approved || record.results.count != 2 || record.results.contains(where: { $0.verdict.outcome != .passed }) {
                print("attached runner diagnostics: approved=\(approved), problems=\(plan.problems.map(\.message)), results=\(record.results.map { "\($0.verdict.outcome.rawValue): \($0.verdict.reason)" })")
            }
            let identities = record.timeline.filter { $0.text.contains("Attached to") }
            check("attached runner: baseline and steps use the same PID across branches", approved && record.results.count == 2 && record.results.allSatisfy { $0.verdict.outcome == .passed } && identities.count == 2 && identities.allSatisfy { $0.text.contains("PID \(userApp.processIdentifier)") } && !userApp.isTerminated)
            let afterRun = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: false))
            do { try await afterRun.open(identifier); check("attached runner: completion releases the PID", true) }
            catch { check("attached runner: completion releases the PID (\(error.localizedDescription))", false) }
            await afterRun.close()
            for (label, assistant, control) in [
                ("Stop", NativeStopAssistant(QARunControl()) as QAAssistant, true),
                ("error", NativeFailAssistant() as QAAssistant, false)
            ] {
                let runControl = (assistant as? NativeStopAssistant)?.control ?? QARunControl()
                let stoppedRunner = QARunner(job: QARunJob(id: "attach-\(label)", scenario: scenario, plan: plan, gate: gate), services: QARunServices(factory: factory, assistant: assistant, confirm: { _ in false }), config: options, control: runControl)
                let stoppedRecord = await stoppedRunner.run()
                let expected = control ? stoppedRecord.results.contains { $0.verdict.interruption == .stoppedByUser } : stoppedRecord.results.contains { $0.verdict.outcome == .blocked }
                let next = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: false))
                do { try await next.open(identifier); check("attached runner: \(label) releases the PID", expected) }
                catch { check("attached runner: \(label) releases the PID (\(error.localizedDescription))", false) }
                await next.close()
            }
            if let firstBranch = plan.branches.first, let firstNode = firstBranch.nodes.first {
                options.startPoint = QAStartPoint(branch: firstBranch.id, node: firstNode)
                let retry = QARunner(job: QARunJob(id: "attach-retry", scenario: scenario, plan: plan, gate: gate), services: QARunServices(factory: factory, assistant: NativeFixtureAssistant(), confirm: { _ in false }), config: options, sessions: runSessions)
                let retried = await retry.run()
                check("attached runner: retry reattaches to the user's process", retried.results.contains { $0.branch == firstBranch.id && $0.nodesMet.contains(firstNode) && $0.verdict.outcome == .uncovered } && NSRunningApplication.runningApplications(withBundleIdentifier: identifier).count == 1 && !userApp.isTerminated)
            }
            await runSessions.close()
            check("attached runner: releasing retained sessions preserves the fixture", !userApp.isTerminated)
        }
    } catch { check("attached: player connects (\(error.localizedDescription))", false); await player.close() }
    userApp.terminate()
    for _ in 0..<40 where !userApp.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
    if !userApp.isTerminated { userApp.forceTerminate() }
}

@MainActor
func liveDense(fixture: URL, rows: Int) async {
    let launch = NSWorkspace.OpenConfiguration()
    launch.createsNewApplicationInstance = true
    launch.activates = false
    launch.arguments = ["--dense", String(rows)]
    let application: NSRunningApplication
    do { application = try await NSWorkspace.shared.openApplication(at: fixture, configuration: launch) }
    catch { check("dense live: launch fixture", false); return }
    let request = QADriverRequest(actor: nil, app: QAApp(id: "dense", name: "Dense"), address: "com.markview.qa-native-demo", login: nil, startupPolicy: .attach)
    let player = QANativeActor(request: request, credentials: QACredentials(username: nil, password: nil), config: .init(bringToFront: true))
    func ref(_ text: String, containing name: String) -> String? {
        for line in text.components(separatedBy: "\n") where line.contains(name) {
            if let range = line.range(of: #"\[e[0-9]+\]"#, options: .regularExpression) {
                return String(line[range].dropFirst().dropLast())
            }
        }
        return nil
    }
    do {
        try await player.open(request.address)
        var observed = try await player.observe()
        for _ in 0..<30 where !observed.snapshot.contains("Visible strikes") {
            try? await Task.sleep(nanoseconds: 100_000_000)
            observed = try await player.observe()
        }
        check("dense live \(rows): deep layout exposes later controls", observed.snapshot.contains("Visible strikes") && observed.snapshot.contains("button \"Positions\"") && observed.snapshot.contains("button \"Activity\""))
        let promptPrefix = String(observed.snapshot.prefix(QAStepPrompt.maxSnapshot))
        check("dense live \(rows): current cross-panel facts fit the real prompt", ["PAPER Connected", "Visible strikes", "Positions", "Activity", "Zero test residue"].allSatisfy { promptPrefix.contains($0) })
        if let table = ref(observed.snapshot, containing: "table \"Option chain\"") {
            var invalidOffset = ""
            do { _ = try await player.perform(QAAction(kind: .inspect, ref: table, amount: -1)) }
            catch { invalidOffset = error.localizedDescription }
            check("dense live: invalid continuation is rejected", invalidOffset.contains("offset"))
            _ = try await player.perform(QAAction(kind: .inspect, ref: table))
            var region = try await player.observe()
            check("dense live \(rows): scoped table exposes price pointer refs", region.snapshot.contains("] cell \"1.20\""))
            if let price = ref(region.snapshot, containing: "] cell \"1.20\"") {
                _ = try await player.perform(QAAction(kind: .click, ref: price))
                let clicked = try await player.observe()
                check("dense live \(rows): real cell click runs the web handler", clicked.snapshot.contains("Selected row 1"))
                if let chain = ref(clicked.snapshot, containing: "table \"Option chain\"") {
                    _ = try await player.perform(QAAction(kind: .inspect, ref: chain))
                }
            } else { check("dense live \(rows): price is a native pointer target", false) }
            region = try await player.observe()
            if rows == 96, let page = ref(region.snapshot, containing: "table \"Option chain\"") {
                check("dense live: first page does not pretend later rows were read", !region.snapshot.contains("row-48"))
                _ = try await player.perform(QAAction(kind: .inspect, ref: page, amount: 48))
                let later = try await player.observe()
                check("dense live: continuation reaches later rows", later.snapshot.contains("row-48"))
            }
            _ = try await player.perform(QAAction(kind: .inspect))
            let whole = try await player.observe()
            check("dense live \(rows): return restores panel controls", whole.snapshot.contains("button \"Positions\""))
        } else { check("dense live \(rows): table is inspectable", false) }
    } catch { check("dense live \(rows): \(error.localizedDescription)", false) }
    await player.close()
    check("dense live \(rows): attached consumer remains running", !application.isTerminated)
    application.terminate()
    for _ in 0..<40 where !application.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
    if !application.isTerminated { application.forceTerminate() }
}

func testManualNativeQA() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard environment["MARKVIEW_MANUAL_NATIVE_QA"] == "1" else { throw XCTSkip("Manual native QA is not enabled.") }
    runQANativeBehaviorChecks(check: check)
    let fixturePath = environment["MARKVIEW_NATIVE_FIXTURE"] ?? ""
    let singlePath = environment["MARKVIEW_NATIVE_SINGLE_FIXTURE"] ?? ""
if !fixturePath.isEmpty {
    await live(fixture: URL(fileURLWithPath: fixturePath))
    if QANativePermissions.current == .granted {
        await liveTwoPlayers()
        await liveDense(fixture: URL(fileURLWithPath: fixturePath), rows: 16)
        await liveDense(fixture: URL(fileURLWithPath: fixturePath), rows: 96)
        await liveAttached(fixture: URL(fileURLWithPath: fixturePath), identifier: "com.markview.qa-native-demo", singleInstance: false)
        if !singlePath.isEmpty {
            await liveAttached(fixture: URL(fileURLWithPath: singlePath), identifier: "com.markview.qa-native-single", singleInstance: true)
        }
    }
} else {
    print("skip live: no fixture application given")
}

// Optional read-only, one-step consumer run. No input actions or tickets are created.
if let identifier = ProcessInfo.processInfo.environment["QA_NATIVE_EXISTING_RUN"] {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { !$0.isTerminated }
    if running.count == 1 {
        let now = Date()
        var scenario = QAScenario(id: "read-only-attach", title: "Read-only attachment", goal: "Observe the running application", appKind: .nativeMacOS,
            apps: [QAApp(id: "app", name: "Application")],
            targets: [QATarget(id: "local", kind: .local, name: "Local", locations: ["app": QALocation(application: QAApplication(bundleIdentifier: identifier, name: "Application", startupPolicy: .attach))])],
            actors: [QAActor(id: "player", name: "Player")],
            nodes: [QANode(id: "observe", kind: .check, title: "Observe the application", detail: "The running application is visible")],
            edges: [], start: "observe", created: now, updated: now)
        scenario.baseline = QACondition(kind: .state, establish: "Observe the current application", verify: "The running application is visible")
        scenario.selectAllBranches()
        let plan = QAPlanner.make(scenario, targetID: "local", savedLogins: [])
        var gate = QAGate(plan: plan)
        let approved = gate.approve(acknowledgedProduction: false)
        var options = QARunner.Config(); options.keepSessions = true; options.captureFrames = false; options.captureInputs = false; options.measureScreens = false
        let runner = QARunner(job: QARunJob(id: "read-only-attach", scenario: scenario, plan: plan, gate: gate), services: QARunServices(factory: QANativeDriverFactory(), assistant: NativeReadOnlyAssistant(identifier), confirm: { _ in false }), config: options)
        let record = await runner.run()
        let identity = record.timeline.filter { $0.text.contains("PID \(running[0].processIdentifier)") }
        check("consumer: baseline and one read-only step pass on PID \(running[0].processIdentifier)", approved && record.results.count == 1 && record.results[0].verdict.outcome == .passed && record.results[0].nodesMet.contains("observe") && identity.count == 1 && !running[0].isTerminated)
        if record.results.contains(where: { $0.verdict.outcome != .passed }) { print("consumer result: \(record.results.map { $0.verdict.reason })") }
    } else { check("consumer: exactly one running process", false) }
}

// Read-only diagnosis of an already running consumer. It never launches or closes it.
if let identifier = ProcessInfo.processInfo.environment["QA_NATIVE_EXISTING_BUNDLE"] {
    let matches = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { !$0.isTerminated }
    if let application = matches.first, matches.count == 1 {
        let driver = QANativeAccessibility(pid: application.processIdentifier)
        await driver.prepare()
        do {
            let reading = try await driver.read()
            print(reading.diagnostics.summary)
            let snapshot = QANativeSnapshot.render(app: "Existing consumer", windowTitle: "Consumer", elements: reading.elements, menus: reading.menus, coverage: QANativeCoverage(omitted: reading.omitted))
            for label in ["Positions", "POSITIONS", "Visible strikes", "Working order", "Active accounts only"] {
                print("Existing consumer contains \(label): \(snapshot.text.contains(label))")
            }
            check("existing consumer reaches visible-strike and account controls", snapshot.text.contains("Visible strikes") && snapshot.text.contains("Active accounts only"))
            print("Existing consumer rendered references: \(snapshot.refs.count)")
            let prefix = String(snapshot.text.prefix(QAStepPrompt.maxSnapshot))
            for label in ["Accounts", "ACCOUNTS", "Connected", "Visible strikes", "Custom (Manual)", "PAPER", "POSITIONS", "Active accounts only", "Legs of working order"] {
                print("Consumer prompt prefix contains \(label): \(prefix.contains(label))")
            }
            check("existing consumer prompt retains simultaneous current panels", ["Accounts overview", "Connected", "Visible strikes", "POSITIONS", "Active accounts only"].allSatisfy { prefix.contains($0) })
            for line in snapshot.text.components(separatedBy: "\n").filter({ $0.contains(" direct children, ") }).prefix(24) {
                print("Consumer route: \(line)")
            }

            let partialTables = Set(QANativeTree.flatten(reading.elements, maxDepth: 64).nodes.filter { $0.element.role == "AXTable" && $0.element.omittedChildren > 0 }.map { $0.element.id })
            if let region = snapshot.refs.first(where: { partialTables.contains($0.value.id) }) {
                await driver.publish(snapshot.refs)
                _ = try await driver.inspect(region.key, offset: 24)
                let scopedReading = try await driver.read()
                let scopedSnapshot = QANativeSnapshot.render(app: "Consumer", windowTitle: "Region", elements: scopedReading.elements, menus: scopedReading.menus, coverage: QANativeCoverage(omitted: scopedReading.omitted, scoped: true))
                check("existing consumer continuation has cell pointer refs", scopedSnapshot.refs.values.contains { $0.kind == "cell" })
                _ = try await driver.inspect("")
                let restored = try await driver.read()
                check("existing consumer returns to whole window", !restored.scoped)
            } else { check("existing consumer exposes truncated chain region", false) }
            let raw = QANativeTree.flatten(reading.elements, maxDepth: 64).nodes
            for (index, node) in raw.enumerated() where node.text == "POSITIONS" || node.name == "POSITIONS" {
                print("Consumer POSITIONS node: \(index), role=\(node.element.role), interactive=\(node.interactive), hidden=\(node.hidden), parent=\(node.parent.map(String.init) ?? "none")")
            }
            for line in snapshot.text.components(separatedBy: "\n") where line.contains("POSITIONS") { print("Consumer POSITIONS line: \(line)") }
            print("Existing consumer raw panels: \(raw.contains { $0.text == "POSITIONS" }), raw visible strikes: \(raw.contains { $0.name == "Visible strikes" })")
            for line in snapshot.text.components(separatedBy: "\n").filter({ $0.contains("inspectable") }).prefix(8) {
                print(String(line.prefix(220)))
            }
        } catch { check("existing consumer observation: \(error.localizedDescription)", false) }
    } else { check("existing consumer has exactly one running instance", false) }
}

}
}
