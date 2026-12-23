import AppKit
import Foundation
import XCTest
@testable import MarkView

/// The one player of the live part, the process it launched and what the checks ask of it.
@MainActor
struct NativeLiveSession {
    let identifier: String
    let password: String
    let player: QANativeActor
    let launched: NSRunningApplication

    func look() async -> QAObservation? { try? await player.observe() }
    func act(_ action: QAAction) async -> String? { try? await player.perform(action) }
    func has(_ observation: QAObservation?, _ part: String) -> Bool { observation?.snapshot.contains(part) == true }
}

/// The references of the fixture application's sign-in form.
struct NativeFormRefs {
    let name: String
    let password: String
    let signIn: String
}

/// The live part with one player: launch, the window and the run of the checks.
extension ManualNativeQAHostTests {
    // MARK: - Live: the fixture application, driven by a real player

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

        await checkLaunchRefusals(identifier: identifier, request: request(identifier + ".missing"), credentials: credentials)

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

        let session = NativeLiveSession(identifier: identifier, password: password, player: player, launched: launched)
        guard let first = await session.look() else { check("live: the window can be read", false); await player.close(); return }
        checkWindowContents(first, identifier: identifier)

        guard let nameRef = ref(first, "text field \"Name\""), let passwordRef = ref(first, "text field \"Password\""), let signInRef = ref(first, "button \"Sign in\"") else {
            check("live: the references of the form were found", false)
            await player.close()
            return
        }
        let refs = NativeFormRefs(name: nameRef, password: passwordRef, signIn: signInRef)
        await checkInspectionAndInputMarks(refs, session: session)
        await checkSigningIn(refs, session: session)
        let afterKey = await checkKeyShortcut(session)
        await checkPasswordIsScrubbed(afterKey, session: session)
        await checkPopUpAndCheckbox(first, session: session)
        await checkMenuEntry(first, session: session)
        await checkPictureAndScrolling(session)
        await checkUnavailableActions(session)
        await checkClosingEndsTheProcess(session)
        print(String(format: "live part took %.1f s", Date().timeIntervalSince(started)))
    }

    private func checkLaunchRefusals(identifier: String, request missingRequest: QADriverRequest, credentials: QACredentials) async {
        // A launch that cannot happen is an error, and nothing is started.
        let missing = QANativeActor(request: missingRequest, credentials: credentials, config: .init(bringToFront: false))
        var notInstalled = false
        do { try await missing.open("com.markview.qa-native-demo.missing") } catch QANativeError.notInstalled { notInstalled = true } catch {}
        check("live: an application that is not installed is an error", notInstalled)
        check("live: nothing was launched for it", NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty)

        let attachMissing = QANativeActor(request: QADriverRequest(actor: nil, app: QAApp(id: "demo", name: "Demo"), address: identifier, login: nil, startupPolicy: .attach), credentials: credentials, config: .init(bringToFront: false))
        var missingBlocked = false
        do { try await attachMissing.open(identifier) } catch { missingBlocked = error.localizedDescription.contains("Open") }
        await attachMissing.close()
        check("attach: missing process is blocked without launch", missingBlocked && NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty)
    }

    private func checkWindowContents(_ first: QAObservation, identifier: String) {
        check("live: the window is read", first.title == "QA Native Demo" && first.address == "app://\(identifier)/QA%20Native%20Demo")
        check("live: the form is shown with names and values", has(first, "text field \"Name\"") && has(first, "(secure field, value hidden)") && has(first, "pop-up \"Role\" = \"Viewer\"")
                && has(first, "checkbox \"Remember me\" (unchecked)") && has(first, "button \"Sign in\"") && has(first, "text \"Not signed in\"") && has(first, "text area \"Notes\""))
        checkMenuAndWindowButtons(first)
    }

    private func checkMenuAndWindowButtons(_ first: QAObservation) {
        check("live: the menu bar is listed, the Apple menu is not", has(first, "] File > Reset") && has(first, "] Edit > Select All") && !has(first, "Apple >") && !has(first, "Recent Items"))
        check("live: the system's window buttons are named", has(first, "button \"Close\"") && has(first, "button \"Zoom\""))
    }

    private func has(_ observation: QAObservation?, _ part: String) -> Bool {
        observation?.snapshot.contains(part) == true
    }
}
