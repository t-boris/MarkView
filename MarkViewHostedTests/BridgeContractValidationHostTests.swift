import Foundation
import SwiftUI
import XCTest
import MarkViewCore
@testable import MarkView

/// The app's three typed bridges over the bundled contract, with what each of them took and refused.
@MainActor private final class BridgesUnderTest {
    let check: BridgeChecks
    let contract: BridgeContract
    let samples: BridgeContractSamples
    private let rawChannels: [String: Any]
    let delegate = RecordingDelegate()
    let editorBridge: WebViewBridge
    private let refusals = BridgeLog()
    private let terminalBridge: TypedWebBridge
    private let terminalHandled = BridgeLog()
    private let discussionBridge: TypedWebBridge
    private let discussionHandled = BridgeLog()

    init(check: BridgeChecks, contract: BridgeContract, raw: [String: Any]) {
        self.check = check
        self.contract = contract
        let definitions = raw["definitions"] as? [String: Any] ?? [:]
        rawChannels = raw["channels"] as! [String: Any]
        samples = BridgeContractSamples(definitions: definitions)
        editorBridge = WebViewBridge(contract: contract)
        terminalBridge = TypedWebBridge(channel: "terminal", contract: contract)
        discussionBridge = TypedWebBridge(channel: "discussion", contract: contract)
        editorBridge.delegate = delegate
        editorBridge.messages.reject = { [refusals] in refusals.lines.append($0) }
    }

    // MARK: - 1. Handlers and contract, both directions

    func assertHandlersAndContractMatch() {
        compare("bridge", registered: editorBridge.messages.registeredTypes)
        compare("discussion", registered: DiscussionThreadView.Coordinator().messages.registeredTypes)
        registerTerminalPayloads()
        compare("terminal", registered: terminalBridge.registeredTypes, label: "terminal payload types")
        registerDiscussionPayloads()
        compare("discussion", registered: discussionBridge.registeredTypes, label: "discussion payload types")
    }

    private func compare(_ channel: String, registered: Set<String>, label: String? = nil) {
        let declared = contract.messageTypes(in: channel)
        let name = label ?? channel
        check(registered.subtracting(declared).isEmpty, "\(name): every registered handler is in the contract (\(registered.count) handlers)",
              "handlers not in the contract: \(registered.subtracting(declared).sorted())")
        check(declared.subtracting(registered).isEmpty, "\(name): every contract message has a handler (\(declared.count) messages)",
              "contract messages without a handler: \(declared.subtracting(registered).sorted())")
    }

    // The terminal and discussion payload types, for the decode check below. The terminal host (TerminalSession) is compared with the
    // contract by the terminal suites, which run the real session.
    private func registerTerminalPayloads() {
        terminalBridge.on(TerminalMessage.Ready.self) { [terminalHandled] _ in terminalHandled.lines.append("ready") }
        terminalBridge.on(TerminalMessage.Input.self) { [terminalHandled] _ in terminalHandled.lines.append("input") }
        terminalBridge.on(TerminalMessage.Resize.self) { [terminalHandled] _ in terminalHandled.lines.append("resize") }
        terminalBridge.on(TerminalMessage.PasteFiles.self) { [terminalHandled] _ in terminalHandled.lines.append("pasteFiles") }
        terminalBridge.on(TerminalMessage.Link.self) { [terminalHandled] _ in terminalHandled.lines.append("link") }
        terminalBridge.on(TerminalMessage.ResolveLinks.self) { [terminalHandled] _ in terminalHandled.lines.append("resolveLinks") }
    }

    private func registerDiscussionPayloads() {
        discussionBridge.on(DiscussionMessage.Ready.self) { [discussionHandled] _ in discussionHandled.lines.append("ready") }
        discussionBridge.on(DiscussionMessage.Copy.self) { [discussionHandled] _ in discussionHandled.lines.append("copy") }
        discussionBridge.on(DiscussionMessage.Save.self) { [discussionHandled] _ in discussionHandled.lines.append("save") }
    }

    func entry(_ channel: String) -> [String: [String: Any]] {
        ((rawChannels[channel] as! [String: Any])["messages"] as! [String: Any]).mapValues { $0 as! [String: Any] }
    }

    // MARK: - 2. Delivery through the real handlers

    func assertSamplesReachTheHandlers() {
        let editorMessages = entry("bridge")
        assertEditorSamplesAreDelivered(editorMessages)
        check(editorMessages.count == 27, "the editor channel declares 27 messages", "\(editorMessages.count)")
        assertTerminalSamplesAreDecoded()
        assertDiscussionSamplesAreDecoded()
    }

    private func assertEditorSamplesAreDelivered(_ editorMessages: [String: [String: Any]]) {
        let expectedCall: [String: String] = [
            "ready": "bridgeEditorReady", "contentChanged": "didUpdateContent", "headingsUpdated": "didExtractHeadings",
            "scrollPosition": "didSelectHeading", "linkClicked": "didClickLink", "editorFontSize": "didChangeEditorFontSize",
            "editorWindowPref": "didSetWindowPref", "canvasOpenFile": "didRequestCanvasOpenFile",
            "saveRequested": "bridgeSaveRequested", "translateRequested": "didRequestTranslation", "selectionAction": "didRequestSelectionAction",
            "featureAction": "didRequestFeatureAction", "refreshRequested": "bridgeRefreshRequested", "generateGraph": "didRequestGraph:sample::",
            "code": "didReceiveCodeAction", "arch": "didReceiveArchitectureAction", "researchMap": "didReceiveResearchMapAction",
            "insightIframeReady": "didReceiveInsightIframeReady", "insightDeepDiveClicked": "didRequestInsightDeepDive",
            "insightBreadcrumbClicked": "didRequestInsightBreadcrumb", "insightRequestSave": "bridgeRequestInsightSave",
            "insightRequestUp": "bridgeRequestInsightUp", "insightRequestRegenerate": "bridgeRequestInsightRegenerate",
            "insightRequestCustomDeepDive": "bridgeRequestInsightCustomDeepDive", "insightRequestExploreAll": "bridgeRequestInsightExploreAll",
            "insightRequestRetrySection": "bridgeRequestInsightRetrySection",
        ]
        // `jsError` only logs; every other message of the editor reaches one delegate call.
        for (type, message) in editorMessages.sorted(by: { $0.key < $1.key }) {
            // The app's own rule for the window prefs lets only the four keys it keeps through.
            let payload: Any = type == "editorWindowPref" ? ["key": "markview-font-size", "value": "13"] : samples.sample(samples.payloadSpec(message))
            // A top-level payload is the object itself, or the array.
            let envelope: [String: Any] = ["type": type, "payload": payload, "doc": "8E1C4B52-0C2E-4D77-9A53-0F0B2E5A7C11"]
            delegate.calls.removeAll()
            let outcome = editorBridge.messages.receive(body: envelope, isMainFrame: true)
            if type == "jsError" {
                check(outcome == .handled, "bridge/jsError: a contract-valid sample is handled (it is logged, not forwarded)", "\(outcome)")
            } else {
                let want = expectedCall[type] ?? "?"
                check(outcome == .handled && delegate.calls == [want], "bridge/\(type): a contract-valid sample reaches \(want)", "\(outcome) \(delegate.calls)")
            }
        }
    }

    private func assertTerminalSamplesAreDecoded() {
        for (type, message) in entry("terminal").sorted(by: { $0.key < $1.key }) {
            terminalHandled.lines.removeAll()
            let outcome = terminalBridge.receive(body: ["type": type, "payload": samples.sample(samples.payloadSpec(message))], isMainFrame: true)
            check(outcome == .handled && terminalHandled.lines == [type], "terminal/\(type): a contract-valid sample reaches its payload type", "\(outcome)")
        }
    }

    private func assertDiscussionSamplesAreDecoded() {
        for (type, message) in entry("discussion").sorted(by: { $0.key < $1.key }) {
            discussionHandled.lines.removeAll()
            let outcome = discussionBridge.receive(body: ["type": type, "payload": samples.sample(samples.payloadSpec(message))], isMainFrame: true)
            check(outcome == .handled && discussionHandled.lines == [type], "discussion/\(type): a contract-valid sample reaches its payload type", "\(outcome)")
        }
    }

    /// What the handlers do with the decoded payload.
    func assertDecodedPayloads() {
        assertDecodedTabAndHeadings()
        assertDecodedActionsAndAppRules()
    }

    private func assertDecodedTabAndHeadings() {
        let tab = UUID()
        let d = editorBridge.messages
        delegate.calls.removeAll(); delegate.documentIDs.removeAll()
        d.receive(body: ["type": "contentChanged", "payload": ["markdown": "# A"], "doc": tab.uuidString], isMainFrame: true)
        check(delegate.documentIDs == [tab], "contentChanged names the tab the page showed (BUG-031)", "\(delegate.documentIDs)")
        delegate.documentIDs.removeAll()
        d.receive(body: ["type": "saveRequested", "payload": [String: Any]()], isMainFrame: true)
        check(delegate.documentIDs == [nil], "a message that names no tab names none", "\(delegate.documentIDs)")
        d.receive(body: ["type": "headingsUpdated", "payload": [["id": "h1", "level": 2, "text": "Two"]]], isMainFrame: true)
        check(delegate.lastHeadings.map { "\($0.id)/\($0.level)/\($0.text)" } == ["h1/2/Two"], "headingsUpdated decodes the array payload", "\(delegate.lastHeadings)")
    }

    private func assertDecodedActionsAndAppRules() {
        let d = editorBridge.messages
        d.receive(body: ["type": "insightRequestExploreAll", "payload": ["sessionId": NSNull()]], isMainFrame: true)
        check(delegate.lastDepth == 1, "an exploreAll without a depth explores one level", "\(String(describing: delegate.lastDepth))")
        d.receive(body: ["type": "featureAction", "payload": ["action": "ask", "text": "t"]], isMainFrame: true)
        check(delegate.lastQuestion == "", "a featureAction without a question carries an empty one")
        delegate.calls.removeAll()
        d.receive(body: ["type": "generateGraph", "payload": ["type": "edit", "editInstruction": "i", "currentMermaid": "m"]], isMainFrame: true)
        check(delegate.calls == ["didRequestGraph:edit:i:m"], "generateGraph edit passes the instruction and the diagram", "\(delegate.calls)")
        d.receive(body: ["type": "arch", "payload": ["action": "openFile", "path": "a/b.swift", "line": 3]], isMainFrame: true)
        check(delegate.lastPayload["path"] as? String == "a/b.swift" && delegate.lastPayload["line"] as? Int == 3,
              "a sub-protocol message hands the delegate every field of the page's payload")
        delegate.calls.removeAll()
        d.receive(body: ["type": "editorFontSize", "payload": ["size": 99.0]], isMainFrame: true)
        d.receive(body: ["type": "editorWindowPref", "payload": ["key": "not-a-pref", "value": "1"]], isMainFrame: true)
        check(delegate.calls.isEmpty, "the app's own rules (text size range, the window pref keys) still apply after the contract", "\(delegate.calls)")
    }

    // MARK: - Refusals

    func assertBadMessagesAreRefused() {
        refusals.lines.removeAll()
        let secret = "TOPSECRET-4711"
        var outcomes: [BridgeOutcome] = []
        outcomes.append(editorBridge.messages.receive(body: ["type": "linkClicked", "payload": ["href": 42, "extra": secret]], isMainFrame: true))
        outcomes.append(editorBridge.messages.receive(body: ["type": "no-such-type\nFAKE LOG LINE", "payload": ["a": secret]], isMainFrame: true))
        outcomes.append(editorBridge.messages.receive(body: ["type": "contentChanged", "payload": ["markdown": ["nested": secret]]], isMainFrame: true))
        outcomes.append(editorBridge.messages.receive(body: "not a dictionary \(secret)", isMainFrame: true))
        outcomes.append(editorBridge.messages.receive(body: ["payload": ["a": 1]], isMainFrame: true))
        outcomes.append(editorBridge.messages.receive(body: ["type": 5, "payload": [String: Any]()], isMainFrame: true))
        check(outcomes.allSatisfy { if case .rejected = $0 { return true } else { return false } }, "a malformed, undeclared or mistyped message is refused", "\(outcomes)")
        check(refusals.lines.count == 6, "each refusal is logged once", "\(refusals.lines)")
        check(!refusals.lines.contains { $0.contains(secret) || $0.contains("42") }, "a refusal names the type and the field, never a value", "\(refusals.lines)")
        check(!refusals.lines.contains { $0.contains("\n") }, "a type name from the page cannot forge a log line", "\(refusals.lines)")
        check(refusals.lines.allSatisfy { $0.count < 200 }, "a refusal line stays short", "\(refusals.lines.map { $0.count })")
    }

    /// A message only the top frame may send, from a sub-frame.
    func assertTopFrameOnlyMessagesAreRefusedFromSubFrames() {
        let editorMessages = entry("bridge")
        for (type, message) in editorMessages where message["mainFrameOnly"] as? Bool == true {
            let body: [String: Any] = ["type": type, "payload": samples.sample(samples.payloadSpec(message))]
            let fromFrame = editorBridge.messages.receive(body: body, isMainFrame: false)
            let fromTop = editorBridge.messages.receive(body: body, isMainFrame: true)
            check(fromFrame != .handled && fromTop == .handled, "bridge/\(type): refused from a sub-frame, taken from the top frame", "\(fromFrame) \(fromTop)")
        }
        check(editorMessages.filter { $0.value["mainFrameOnly"] as? Bool == true }.count == 10, "ten editor messages are top-frame only (researchMap and the nine insight messages)")
    }
}

final class BridgeContractValidationHostTests: XCTestCase {
    @MainActor func testContractValidation() throws {
        let check = BridgeChecks(detailLimit: 500)

        let editor = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Editor")).deletingLastPathComponent().path
        let contractURL = URL(fileURLWithPath: editor + "/js/bridge-contract.json")
        let previousContract = BridgeContract.bundledURL
        defer { BridgeContract.bundledURL = previousContract }
        BridgeContract.bundledURL = contractURL
        let contract = try BridgeContract(contentsOf: contractURL)
        let raw = try! JSONSerialization.jsonObject(with: Data(contentsOf: contractURL)) as! [String: Any]
        check(Set(contract.channels.keys) == ["bridge", "discussion", "terminal"], "the contract declares the channels bridge, discussion and terminal", "\(contract.channels.keys)")
        let counts = contract.channels.mapValues { $0.count }
        print("contract messages per channel: \(counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")

        let bridges = BridgesUnderTest(check: check, contract: contract, raw: raw)
        bridges.assertHandlersAndContractMatch()
        bridges.assertSamplesReachTheHandlers()
        bridges.assertDecodedPayloads()
        bridges.assertBadMessagesAreRefused()
        bridges.assertTopFrameOnlyMessagesAreRefusedFromSubFrames()

        // MARK: - 3. The page's validator and the app's validator agree

        let page = BridgePageValidator(contract: contract, samples: bridges.samples, check: check, editor: editor)
        page.assertThePageHasOnlySend()
        page.assertAgreesWithTheApp(bridges.entry)
        page.assertChannelAndTypeAreCheckedByThePage()
        page.assertTheEnvelopeNamesTheTabAndNeedsAContract()

        print("Bridge contract validation hosted checks: \(check.checks)")
        XCTAssertEqual(check.failures, 0)
    }
}
