import AppKit
import Foundation
import ImageIO
import XCTest
@testable import MarkView

/// What the player does in the fixture application, and what it refuses.
extension ManualNativeQAHostTests {
    func checkInspectionAndInputMarks(_ refs: NativeFormRefs, session: NativeLiveSession) async {
        var secureInspection = ""
        do { _ = try await session.player.perform(QAAction(kind: .inspect, ref: refs.password)) }
        catch { secureInspection = error.localizedDescription }
        check("live: inspection refuses a secure field without exposing its value", secureInspection.contains("not a field") && !secureInspection.contains("hunter2"))
        var staleInspection = ""
        do { _ = try await session.player.perform(QAAction(kind: .inspect, ref: "e9999")) }
        catch { staleInspection = error.localizedDescription }
        check("live: inspection refuses a reference absent from the current snapshot", staleInspection.contains("not an element"))
        let clickMark = await session.player.inputMark(for: QAAction(kind: .click, ref: refs.signIn))
        let fieldMark = await session.player.inputMark(for: QAAction(kind: .fill, ref: refs.name, text: "{{password}}"))
        check("live: input markers locate the native control and field", clickMark.target != nil && fieldMark.target != nil && clickMark.target != fieldMark.target)
        check("live: marker labels do not repeat typed values", fieldMark.label == "Type text")
    }

    func checkSigningIn(_ refs: NativeFormRefs, session: NativeLiveSession) async {
        // A wrong password first, typed as plain text; then the real one through the placeholder.
        let filled = await session.act(QAAction(kind: .fill, ref: refs.name, text: "{{username}}"))
        check("live: a text field is filled with the player's user name", filled?.hasPrefix("Typed into text field \"Name\"") == true)
        _ = await session.act(QAAction(kind: .fill, ref: refs.password, text: "not-the-password"))
        _ = await session.act(QAAction(kind: .click, ref: refs.signIn))
        let wrong = await session.look()
        check("live: a wrong password is refused by the application", session.has(wrong, "text \"Wrong password\"") && session.has(wrong, "text field \"Name\" = \"Tester\""))
        let typed = await session.act(QAAction(kind: .fill, ref: refs.password, text: "{{password}}"))
        let pressed = await session.act(QAAction(kind: .click, ref: refs.signIn))
        let signedIn = await session.look()
        check("live: the password placeholder is filled by the player and signs in", session.has(signedIn, "text \"Signed in as Tester\"") && session.has(signedIn, "(secure field, value hidden)"))
        check("live: what the player answers never repeats the password", [filled, typed, pressed].allSatisfy { $0 != nil && !$0!.contains(session.password) } && typed?.contains("Typed into") == true && pressed?.hasPrefix("Pressed button") == true)
        check("live: no look shows the password", !(signedIn?.snapshot.contains(session.password) ?? true) && signedIn?.address.contains(session.password) == false)
    }

    func checkKeyShortcut(_ session: NativeLiveSession) async -> QAObservation? {
        // A key reaches the application: cmd+r is File > Reset, so the form is cleared.
        let keyed = await session.act(QAAction(kind: .key, text: "cmd+r"))
        let afterKey = await session.look()
        check("live: a key shortcut is pressed in the application", keyed == "Pressed cmd+r" && session.has(afterKey, "text \"Not signed in\"") && session.has(afterKey, "text field \"Name\"") && !session.has(afterKey, "= \"Tester\""))
        return afterKey
    }

    func checkPasswordIsScrubbed(_ afterKey: QAObservation?, session: NativeLiveSession) async {
        // The password never gets to the assistant, even when the page shows it.
        if let again = ref(afterKey, "text field \"Name\"") {
            _ = await session.act(QAAction(kind: .fill, ref: again, text: "{{password}}"))
            let shown = await session.look()
            check("live: a password that the page shows is scrubbed from the look", session.has(shown, "text field \"Name\" = \"" + QACredentials.mask + "\"") && !session.has(shown, session.password))
        }
    }

    private func checkPopUpChoices(_ roleRef: String, session: NativeLiveSession) async {
        let chose = await session.act(QAAction(kind: .select, ref: roleRef, text: "editor"))
        let editor = await session.look()
        check("live: a pop-up item is chosen by its title, ignoring case", chose?.hasPrefix("Chose Editor") == true && session.has(editor, "pop-up \"Role\" = \"Editor\""))
        _ = await session.act(QAAction(kind: .select, ref: ref(editor, "pop-up \"Role\"") ?? roleRef, text: "dmi"))
        check("live: a part of the title will do", session.has(await session.look(), "pop-up \"Role\" = \"Admin\""))
        var refused = ""
        do { _ = try await session.player.perform(QAAction(kind: .select, ref: ref(await session.look(), "pop-up \"Role\"") ?? roleRef, text: "Owner")) } catch { refused = error.localizedDescription }
        check("live: a choice that does not exist lists the choices", refused.contains("The choices are: Viewer, Editor, Admin"))
    }

    func checkPopUpAndCheckbox(_ first: QAObservation, session: NativeLiveSession) async {
        // A pop-up and a checkbox.
        let current = (await session.look()) ?? first
        if let roleRef = ref(current, "pop-up \"Role\""), let rememberRef = ref(current, "checkbox \"Remember me\"") {
            await checkPopUpChoices(roleRef, session: session)
            _ = await session.act(QAAction(kind: .click, ref: ref(await session.look(), "checkbox \"Remember me\"") ?? rememberRef))
            check("live: a checkbox is pressed", session.has(await session.look(), "checkbox \"Remember me\" (checked)"))
        } else {
            check("live: the pop-up and the checkbox were found", false)
        }
    }

    func checkMenuEntry(_ first: QAObservation, session: NativeLiveSession) async {
        // The menu entry.
        if let resetRef = ref((await session.look()) ?? first, "] File > Reset") {
            let reset = await session.act(QAAction(kind: .click, ref: resetRef))
            let afterMenu = await session.look()
            check("live: a menu entry is pressed", reset?.hasPrefix("Pressed menu item \"File > Reset\"") == true && session.has(afterMenu, "text \"Not signed in\"") && session.has(afterMenu, "pop-up \"Role\" = \"Viewer\"")
                    && session.has(afterMenu, "checkbox \"Remember me\" (unchecked)"))
        } else {
            check("live: the menu entry was found", false)
        }
    }

    func checkPictureAndScrolling(_ session: NativeLiveSession) async {
        // The picture, the measures and scrolling.
        let before = await session.player.screenshot()
        var size = (0, 0)
        if let before, let source = CGImageSourceCreateWithData(before as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) { size = (image.width, image.height) }
        check("live: a picture of the window is a PNG of plausible size", before != nil && before!.starts(with: [0x89, 0x50, 0x4E, 0x47]) && (300...800).contains(size.0) && (240...700).contains(size.1) && before!.count > 2000)
        let evidence = await session.player.measure()
        check("live: the window is measured and clean", evidence != nil && evidence!.isClean)
        let down = await session.act(QAAction(kind: .scroll, direction: "down"))
        try? await Task.sleep(nanoseconds: 700_000_000)
        let scrolled = await session.player.screenshot()
        check("live: the notes scroll down and the picture shows it", down?.hasPrefix("Scrolled down") == true && scrolled != nil && scrolled != before)
        let up = await session.act(QAAction(kind: .scroll, direction: "up"))
        check("live: and up", up?.hasPrefix("Scrolled up") == true)
        let top = await session.act(QAAction(kind: .scroll, direction: "up"))
        check("live: at the top it says so", top == "The view is already at the top.")
    }

    func checkUnavailableActions(_ session: NativeLiveSession) async {
        // What a native application cannot do.
        var refusals: [String] = []
        for action in [QAAction(kind: .navigate, url: "https://example.com"), QAAction(kind: .http, url: "/x", method: "GET")] {
            do { _ = try await session.player.perform(action) } catch { refusals.append(error.localizedDescription) }
        }
        check("live: navigate and http are not available", refusals.count == 2 && refusals.allSatisfy { $0.hasSuffix("is not available for a native application.") })
        var armed = true
        do { try await session.player.arm(QAFault(urlPattern: "/x", mode: .fail)) } catch { armed = false }
        let hits = await session.player.faultHits()
        check("live: a network fault cannot be armed, and none is ever met", !armed && hits == 0)
        var unknown = ""
        do { _ = try await session.player.perform(QAAction(kind: .click, ref: "e9999")) } catch { unknown = error.localizedDescription }
        check("live: a reference that is not on the screen is an error", unknown.contains("not an element"))
        var notAKey = ""
        do { _ = try await session.player.perform(QAAction(kind: .key, text: "cmd+nokey")) } catch { notAKey = error.localizedDescription }
        check("live: a key that does not exist is an error", notAKey.contains("is not a key"))
        let waited = await session.act(QAAction(kind: .wait, amount: 50))
        check("live: waiting waits", waited == "Waited 50 ms")
    }

    func checkClosingEndsTheProcess(_ session: NativeLiveSession) async {
        // The player never took the focus, and closing ends exactly its own process.
        check("live: the application was never brought to the front", !session.launched.isActive)
        await session.player.close()
        var gone = false
        for _ in 0..<40 where !gone { gone = session.launched.isTerminated; if !gone { try? await Task.sleep(nanoseconds: 100_000_000) } }
        check("live: closing ends the process", gone && NSRunningApplication.runningApplications(withBundleIdentifier: session.identifier).isEmpty)
        var afterClose = ""
        do { _ = try await session.player.observe() } catch { afterClose = error.localizedDescription }
        let pictureAfterClose = await session.player.screenshot()
        check("live: a closed player answers that it is not open, and has no picture", afterClose == QANativeError.notOpen.errorDescription && pictureAfterClose == nil)
        await session.player.close()
        check("live: closing twice is harmless", true)
    }
}
