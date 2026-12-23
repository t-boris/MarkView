import Foundation
import XCTest
@testable import MarkView

/// One hostile value in every shape a bridge command carries it.
private struct HostileCommandValue {
    let text: String
    let objectJSON: String
    let url: URL
    let base: String
    let skeleton: InsightSkeleton

    init(_ text: String) {
        // A JSON text that holds the hostile value: the page parses it and must see the same value.
        objectJSON = String(data: try! JSONSerialization.data(withJSONObject: ["title": text, "list": [text, 1, true]]), encoding: .utf8)!
        url = URL(fileURLWithPath: "/tmp/" + text.prefix(200).replacingOccurrences(of: "/", with: "_") + "/")
        var base = url.absoluteString
        if !base.hasSuffix("/") { base += "/" }
        skeleton = InsightSkeleton(title: text, suggestedTheme: nil, sections: [])
        self.text = text
        self.base = base
    }
}

/// Documents and every other command of the bridge, with hostile values.
extension EditorHostileValuesPage {
    func documentsRoundTripThroughThePage(_ hostile: [(name: String, value: String)]) {
        _ = page("window.__evil = 0; return 'ok';")
        for item in hostile where !item.value.contains("\u{1}") && item.value != "" {
            let tab = UUID()
            delegate.lastContent = nil
            var completed = false
            bridge.loadContent(item.value, documentID: tab, into: web) { completed = true }
            spin(20) { completed && delegate.lastContent == item.value }
            check(delegate.lastContent == item.value && delegate.documentIDs.last == tab,
                  "loadContent: \(item.name) comes back from the page as the same markdown", "\(delegate.lastContent?.count ?? -1) of \(item.value.count) characters")
        }
        check(page("return String(window.__evil);") == "0", "no markdown ran code in the page")
    }

    func everyCommandPassesValuesUnchanged(_ hostile: [(name: String, value: String)]) {
        let commands = ["mvSetDocument", "setContent", "setCodeContent", "setStructuredContent", "setDocumentBase", "scrollToHeading", "setTheme",
                        "updateInsightSection", "setInsightStatus", "setInsightError", "revealStructure", "documentGotoLine", "codeGotoLine",
                        "mvResearchMapSet", "showArchitecture", "setArchitectureProgress", "setProjectOperations", "setCodeNotes", "setCodeAudit", "onCodeNavEvent",
                        "setDataContent", "loadInsightSkeleton", "releaseInsightBlobs"]
        _ = page("""
        window.__spy = [];
        for (const name of names) {
          window[name] = function () { window.__spy.push({ name: name, args: Array.prototype.slice.call(arguments) }); };
        }
        return 'ok';
        """, ["names": commands])

        let documentID = UUID()
        for item in hostile {
            let value = HostileCommandValue(item.value)
            sendCommands(value, documentID: documentID)
            spin(0.3) { false }   // the commands are queued in order; the next call of the page runs after all of them
            let result = compare(expectedCalls(value, documentID: documentID))
            check(result == "ok", "every bridge command passes \(item.name) unchanged", result)
        }
        check(page("return String(window.__evil);") == "0", "no value ran code in the page")
    }

    private func sendCommands(_ value: HostileCommandValue, documentID: UUID) {
        let text = value.text, objectJSON = value.objectJSON, url = value.url
        let skeleton = value.skeleton

        bridge.loadCodeContent(.init(content: text, language: text, fileName: text, returnLabel: text), documentID: documentID, into: web)
        bridge.loadStructuredContent(text, fileType: text, documentID: documentID, into: web) {}
        bridge.setDocumentBase(url, in: web)
        bridge.scrollToHeading(text, in: web)
        bridge.setTheme(WebThemeArguments(id: text, accent: text, payload: objectJSON), in: web)
        bridge.updateInsightSection(sessionId: text, sectionId: text, htmlChunk: text, into: web)
        bridge.setInsightStatus(sessionId: text, message: text, phase: text, into: web)
        bridge.setInsightError(sessionId: text, message: text, retryable: true, into: web)
        bridge.revealStructure(pathJSON: text, line: 7, in: web)
        bridge.setResearchMap(objectJSON, documentID: documentID, in: web)
        bridge.showArchitecture(objectJSON, in: web)
        bridge.setArchitectureProgress(objectJSON, in: web)
        bridge.setProjectOperations(objectJSON, in: web)
        bridge.setCodeNotes(objectJSON, in: web)
        bridge.setCodeAudit(objectJSON, in: web)
        bridge.sendCodeNavEvent(objectJSON, in: web)
        bridge.loadInsightSkeleton(skeleton: skeleton, sessionId: text, nodeId: text, breadcrumbs: [(text, text)], into: web)
        bridge.revealCodeLine(3, endLine: nil, in: web)
        bridge.revealDocumentLine(4, in: web)
        bridge.loadDataContent(url, fileType: text, reload: false, documentID: documentID, into: web)
    }

    private func expectedCalls(_ value: HostileCommandValue, documentID: UUID) -> [[String: Any]] {
        let text = value.text, objectJSON = value.objectJSON, url = value.url
        let base = value.base
        let parsed: [String: Any] = ["title": text, "list": [text, 1, true]]
        let docArgs: [String: Any] = ["name": "mvSetDocument", "args": [documentID.uuidString]]
        let source = DataFileSchemeHandler.address(of: url)
        let expected: [[String: Any]] = [
            docArgs, ["name": "setCodeContent", "args": [text, text, text, text]],
            docArgs, ["name": "setStructuredContent", "args": [text, text]],
            ["name": "setDocumentBase", "args": [base]],
            ["name": "scrollToHeading", "args": [text]],
            ["name": "setTheme", "args": [text, text, parsed]],
            ["name": "updateInsightSection", "args": [text, text, text]],
            ["name": "setInsightStatus", "args": [text, text, text]],
            ["name": "setInsightError", "args": [text, text, true]],
            ["name": "revealStructure", "args": [text, 7]],
            ["name": "mvResearchMapSet", "args": [documentID.uuidString, parsed]],
            ["name": "showArchitecture", "args": [parsed]],
            ["name": "setArchitectureProgress", "args": [parsed]],
            ["name": "setProjectOperations", "args": [parsed]],
            ["name": "setCodeNotes", "args": [parsed]],
            ["name": "setCodeAudit", "args": [parsed]],
            ["name": "onCodeNavEvent", "args": [parsed]],
            ["name": "loadInsightSkeleton", "args": [["title": text, "sections": []] as [String: Any], text, text, [["nodeId": text, "title": text]]]],
            ["name": "codeGotoLine", "args": [3, 3]],
            ["name": "documentGotoLine", "args": [4]],
            docArgs, ["name": "setDataContent", "args": [["src": source, "kind": text, "name": url.lastPathComponent, "reload": false] as [String: Any]]],
        ]
        return expected
    }

    func commandsWithoutAValueStillReachThePage() {
        bridge.releaseInsightBlobs(into: web)
        bridge.clearDocument(in: web)
        spin(0.5) { false }
        check(compare([["name": "releaseInsightBlobs", "args": [] as [Any]], ["name": "mvSetDocument", "args": [""]]]) == "ok", "a command without a value is a plain call, and clearDocument names no tab")
    }
}
