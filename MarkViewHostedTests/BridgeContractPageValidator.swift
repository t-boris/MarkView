import Foundation
import JavaScriptCore
import MarkViewCore
@testable import MarkView

/// The page's own validator (`mv-kit.js` in a JavaScript context) beside the app's validator.
@MainActor final class BridgePageValidator {
    private let contract: BridgeContract
    private let samples: BridgeContractSamples
    private let check: BridgeChecks
    private let context = JSContext()!
    private var jsErrors: [String] = []
    private var jsPosted: [[String: Any]] = []

    /// How many cases both validators were given, and where they differ.
    private struct Agreement {
        var compared = 0
        var disagreements: [String] = []
    }

    init(contract: BridgeContract, samples: BridgeContractSamples, check: BridgeChecks, editor: String) {
        self.contract = contract
        self.samples = samples
        self.check = check
        let consoleErrors: @convention(block) (JSValue) -> Void = { [weak self] in self?.jsErrors.append($0.toString() ?? "") }
        let post: @convention(block) (JSValue) -> Void = { [weak self] in self?.jsPosted.append($0.toDictionary() as? [String: Any] ?? [:]) }
        context.evaluateScript("var window = this; var console = {};")
        context.objectForKeyedSubscript("console")!.setObject(consoleErrors, forKeyedSubscript: "error" as NSString)
        context.evaluateScript("window.webkit = { messageHandlers: {} };")
        for channel in ["bridge", "discussion", "terminal"] {
            let handler = JSValue(newObjectIn: context)!
            handler.setObject(post, forKeyedSubscript: "postMessage" as NSString)
            context.evaluateScript("window.webkit.messageHandlers")!.setObject(handler, forKeyedSubscript: channel as NSString)
        }
        // The page gets exactly what the app's user script hands it.
        context.evaluateScript(contract.userScript.source)
        context.evaluateScript(try! String(contentsOfFile: editor + "/js/mv-kit.js", encoding: .utf8))
    }

    func assertThePageHasOnlySend() {
        check(context.evaluateScript("typeof mvBridge.send")!.toString() == "function" && context.evaluateScript("typeof mvBridge.register")!.toString() == "undefined",
              "mv-kit.js gives the page mvBridge.send and nothing of the old string registry")
    }

    private func jsSends(_ channel: String, _ type: String, _ payload: Any) -> (sent: Bool, error: String) {
        jsPosted.removeAll(); jsErrors.removeAll()
        let json = String(data: try! JSONSerialization.data(withJSONObject: [payload]), encoding: .utf8)!
        let result = context.evaluateScript("mvBridge.send(\(String(data: try! JSONSerialization.data(withJSONObject: [type]), encoding: .utf8)!.dropFirst().dropLast()), JSON.parse('\(json.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'"))')[0], '\(channel)')")!
        return (result.toBool() && jsPosted.count == 1, jsErrors.joined(separator: " | "))
    }

    func assertAgreesWithTheApp(_ messages: @MainActor (String) -> [String: [String: Any]]) {
        var agreement = Agreement()
        for channel in ["bridge", "discussion", "terminal"] {
            for (type, message) in messages(channel).sorted(by: { $0.key < $1.key }) {
                let spec = samples.payloadSpec(message)
                let valid = samples.sample(spec)
                for (what, payload, expected) in cases(of: message, spec: spec, valid: valid) {
                    compare(channel, type, (what, payload, expected), into: &agreement)
                }
            }
        }
        check(agreement.disagreements.isEmpty, "the page and the app accept and refuse the same \(agreement.compared) cases", agreement.disagreements.prefix(8).joined(separator: "\n"))
        check(agreement.compared > 300, "enough cases were compared (\(agreement.compared))")
    }

    private func cases(of message: [String: Any], spec: Any, valid: Any) -> [(String, Any, Bool)] {
        var cases: [(String, Any, Bool)] = [("valid sample", valid, true)]
        if var object = valid as? [String: Any] {
            object["unlisted"] = "extra"
            cases.append(("an unlisted field", object, true))
            cases += absentOptionalCases(of: message, in: object)
        }
        for (what, broken) in samples.mutations(spec, valid) { cases.append((what, broken, false)) }
        return cases
    }

    private func absentOptionalCases(of message: [String: Any], in object: [String: Any]) -> [(String, Any, Bool)] {
        var cases: [(String, Any, Bool)] = []
        for (name, field) in (message["fields"] as? [String: Any] ?? [:]) where samples.resolved(field).optional {
            var absent = object; absent.removeValue(forKey: name)
            cases.append(("\(name) absent", absent, true))
            var nulled = object; nulled[name] = NSNull()
            cases.append(("\(name) null", nulled, true))
        }
        return cases
    }

    private func compare(_ channel: String, _ type: String, _ tried: (what: String, payload: Any, expected: Bool),
                         into agreement: inout Agreement) {
        let (what, payload, expected) = tried
        let swiftSays = contract.problem(with: payload, against: contract.channels[channel]![type]!.payload, at: "payload") == nil
        let jsSays = jsSends(channel, type, payload)
        agreement.compared += 1
        if swiftSays != expected || jsSays.sent != expected {
            agreement.disagreements.append("\(channel)/\(type) \(what): expected \(expected ? "accept" : "refuse"), app \(swiftSays ? "accepts" : "refuses"), page \(jsSays.sent ? "sends" : "refuses")")
        }
        if !expected && !jsSays.sent && jsSays.error.contains("TOPSECRET") { agreement.disagreements.append("\(channel)/\(type) \(what): the page's refusal names a value") }
    }

    /// What only the page can see: channel and type.
    func assertChannelAndTypeAreCheckedByThePage() {
        check(!jsSends("bridge", "no-such-type", [String: Any]()).sent && jsErrors.joined().contains("bridge/no-such-type is not in the contract"), "the page refuses a type that is not declared, and says so on the console", jsErrors.joined())
        check(!jsSends("nope", "ready", [String: Any]()).sent && jsErrors.joined().contains("channel nope is not in the contract"), "the page refuses a channel that is not declared", jsErrors.joined())
        check(!jsSends("terminal", "contentChanged", ["markdown": "x"]).sent, "a type of another channel is refused")
        check(jsSends("bridge", "ready", [String: Any]()).sent && jsPosted.first?["type"] as? String == "ready" && jsPosted.first?["payload"] != nil && jsPosted.first?["doc"] as? String == "",
              "a valid message is posted as {type, payload, doc}")
    }

    func assertTheEnvelopeNamesTheTabAndNeedsAContract() {
        context.evaluateScript("window.mvDocumentId = 'tab-1'")
        _ = jsSends("bridge", "ready", [String: Any]())
        check(jsPosted.first?["doc"] as? String == "tab-1", "the message names the tab the page shows")
        jsPosted.removeAll()
        context.evaluateScript("mvBridge.send('ready')")
        check(jsPosted.count == 1 && (jsPosted[0]["payload"] as? [String: Any])?.isEmpty == true, "a message without a payload posts an empty one where the contract allows")
        // A page with no contract sends nothing, and says so once.
        jsPosted.removeAll(); jsErrors.removeAll()
        context.evaluateScript("delete window.mvBridgeContract; mvBridge.send('ready', {}, 'bridge'); mvBridge.send('ready', {}, 'bridge');")
        check(jsPosted.isEmpty && jsErrors.count == 1 && jsErrors[0].contains("no bridge contract"), "a page without a contract posts nothing and says so once", "\(jsPosted) \(jsErrors)")
    }
}
