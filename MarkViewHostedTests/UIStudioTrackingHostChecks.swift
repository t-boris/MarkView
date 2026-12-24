// REQ-012: every change is tracked in a feature.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// REQ-012 in a real session: the applied changes of a conversation are one feature with a requirement each and a repair
/// is a fixed bug linked to it, with the pictures; Switch moves a record and Undo marks it reverted, without deleting
/// anything; Clear starts the next feature; and the fake secret reaches no record.
@MainActor
func trackingChecks(_ stage: StudioStageRun) async {
    let run = StudioTrackingChecks(stage)
    run.prepareTrackedFile()
    await run.checkFirstChangeMakesFeature()
    run.checkRequirementRecord()
    await run.checkSecondChange()
    await run.checkRepairMakesBug()
    await run.checkSwitchingRecords()
    await run.checkSwitchRequirementToBug()
    await run.checkUndoRecords()
    await run.checkClearStartsNewFeature()
}

@MainActor
final class StudioTrackingChecks: StudioStageRun {
    var fm: FileManager!
    var fake: String = ""
    var featuresBefore: Set<String> = []
    var first: StudioOperation?
    var feature: String = ""
    var second: StudioOperation?
    var third: StudioOperation?
    var bugID: String?
    var moved: StudioOperation?

    func plan(_ search: String, _ replace: String, kind: String = "change", reason: String = "A new look", summary: String = "Restyled a rule") -> [String: Any] {
        ["scope": "theme", "scopeNote": "", "needsClarification": false, "question": "", "options": [], "summary": summary,
         "edits": [["path": "web/track.css", "search": search, "replace": replace]], "changeKind": kind, "changeReason": reason]
    }

    func change(_ request: String, _ plan: [String: Any]) async -> StudioOperation? {
        assistant.lock.withLock { assistant.edits = [plan] }
        session.change(request)
        _ = await idle()
        return session.history.last { $0.request == request }
    }

    func operation(_ id: String?) -> StudioOperation? { session.history.first { $0.id == id } }

    func requirements(_ slug: String) -> [FeatureStore.Written] { store.objects.filter { $0.slug == slug && $0.kind == .requirement } }

    func object(_ slug: String, _ id: String?) -> FeatureStore.Written? { store.objects.first { $0.slug == slug && $0.id == id } }

    func bugFile(_ id: String?) -> String {
        guard let id, !id.isEmpty else { return "" }
        return store.bugFiles.first { $0.lastPathComponent.hasPrefix(id + "-") }.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}

extension StudioTrackingChecks {
    func prepareTrackedFile() {
        watchdog.reached("REQ-012 every change is tracked as a requirement or a bug")
        fm = FileManager.default
        let css = root.appendingPathComponent("web/track.css")
        // Rules apart from each other, so that undoing one change never overlaps the next.
        let filler = (1...4).map { "/* spacer \($0) */" }.joined(separator: "\n")
        try? [".a { color: red; }", ".b { color: green; }", ".c { color: blue; }", ".d { color: gray; }"].map { $0 + "\n" + filler }
            .joined(separator: "\n").appending("\n").write(to: css, atomically: true, encoding: .utf8)
        fake = "sk-" + "mvfake" + "Q7x9K2p4L8z3W6r1"
    }

    func checkFirstChangeMakesFeature() async {
        session.clearConversation()
        featuresBefore = Set(store.overviews.keys)
        first = await change("Make the first rule darker", plan(".a { color: red; }", ".a { color: darkred; }"))
        feature = first?.tracking?.feature ?? ""
        let overview = store.overviews[feature]
        studioCheck("REQ-012 the first change of a conversation creates a feature titled from its request",
              first?.status == .applied && !feature.isEmpty && !featuresBefore.contains(feature) && session.conversationFeature == feature
              && overview?.front.string("title") == "UI Studio: Make the first rule darker",
              "\(first?.status.rawValue ?? "nil") \(feature) \(session.notice ?? "")")
        studioCheck("REQ-012 the feature is a UI Studio intake being implemented", overview?.front.string("intake") == "ui-studio"
              && overview?.front.string("status") == "implementing" && overview?.body.contains("## UI Studio conversation") == true)
        let featureMoves = store.testTransitions.filter { $0.kind == .feature && $0.issue == feature && $0.phase == .applied }.map(\.to)
        studioCheck("lifecycle: the feature reaches implementing through the lifecycle: a specification stage, then the hand-off as start evidence",
              featureMoves.contains("draft") && featureMoves.contains("implementing"), "\(featureMoves)")
    }

    func checkRequirementRecord() {
        let req1 = object(feature, first?.tracking?.id)
        studioCheck("REQ-012 a change is an implemented requirement with its request, element, scope, files, checks and patch",
              first?.tracking?.id == "REQ-001" && req1?.front.string("status") == "implemented"
              && ["- [x] Application rebuilt and reloaded", "- Request: Make the first rule darker", "- Element: `button.cta",
                  "- Scope: Shared theme", "- Files: `web/track.css`", "```diff", "+.a { color: darkred; }"].allSatisfy { req1?.body.contains($0) == true },
              req1?.body ?? "nil")
        let sources = req1?.front.strings("sources") ?? []
        studioCheck("REQ-012 the before and after captures are the requirement's sources", sources.count == 2
              && sources.allSatisfy { id in store.objects.contains { $0.slug == feature && $0.kind == .source && $0.id == id && !$0.front.string("file").isEmpty } }
              && first?.tracking?.pictures.count == 2 && first?.tracking?.pictures.allSatisfy { fm.fileExists(atPath: root.appendingPathComponent($0).path) } == true,
              "\(sources) \(first?.tracking?.pictures ?? [])")
    }

    func checkSecondChange() async {
        second = await change("Make the second rule lighter", plan(".b { color: green; }", ".b { color: lightgreen; }"))
        studioCheck("REQ-012 two changes make one feature with two requirements", second?.tracking?.feature == feature && second?.tracking?.id == "REQ-002"
              && requirements(feature).count == 2 && Set(store.overviews.keys).subtracting(featuresBefore) == [feature],
              "\(second?.tracking.map { "\($0.id) \($0.feature)" } ?? "nil") \(requirements(feature).count)")
    }

    func checkRepairMakesBug() async {
        third = await change("Fix the third rule; the debug key \(fake) shows over the price",
                                 plan(".c { color: blue; }", ".c { color: blue; } /* api_key=\(fake) */", kind: "repair",
                                      reason: "The debug key \(fake) covered the price", summary: "Hid the key \(fake)"))
        bugID = third?.tracking?.id
        let bug = bugFile(bugID)
        studioCheck("REQ-012 a repair is a fixed bug linked to the feature, not a requirement", third?.tracking?.isBug == true && third?.changeKind == .repair
              && bug.contains("status: fixed") && bug.contains("feature: \(feature)") && requirements(feature).count == 2, bug)
        let link = bug.range(of: #"\(\.\./[^)]+\.png\)"#, options: .regularExpression).map { String(bug[$0].dropFirst().dropLast()) }
        let linked = link.flatMap { store.bugsFolder?.appendingPathComponent($0).standardizedFileURL.path }
        studioCheck("REQ-012 the bug has steps, expected and actual from the request, and its pictures",
              ["## Steps to reproduce", "## Expected\n\nFix the third rule", "## Actual\n\nThe debug key", "![Before"].allSatisfy { bug.contains($0) }
              && linked.map { fm.fileExists(atPath: $0) } == true, "\(linked ?? "no picture link")\n\(bug)")
    }

    func checkSwitchingRecords() async {
        session.switchTracking(third?.id ?? "")
        _ = await idle()
        let switched = operation(third?.id)
        let closedBug = bugFile(bugID)
        studioCheck("REQ-012 Switch moves a bug to a requirement and closes the bug with a note", switched?.tracking?.id == "REQ-003"
              && switched?.tracking?.feature == feature && switched?.changeKind == .change && closedBug.contains("status: closed")
              && closedBug.contains("Recorded as REQ-003 of \(feature) instead")
              && object(feature, "REQ-003")?.front.strings("sources") == third?.tracking?.sources
              && object(feature, "REQ-003")?.body.contains("Moved from \(bugID ?? "-")") == true,
              "\(switched?.tracking?.id ?? "nil") \(session.notice ?? "")\n\(closedBug)")
    }

    func checkSwitchRequirementToBug() async {
        session.switchTracking(second?.id ?? "")
        _ = await idle()
        moved = operation(second?.id)
        let req2 = object(feature, "REQ-002")
        let movedBug = bugFile(moved?.tracking?.id)
        studioCheck("REQ-012 Switch moves a requirement to a bug and marks the requirement superseded", moved?.tracking?.isBug == true
              && req2?.front.string("status") == "superseded" && req2?.body.contains("Recorded as \(moved?.tracking?.id ?? "-") instead") == true
              && movedBug.contains("status: fixed") && movedBug.contains("Moved from REQ-002"), "\(moved?.tracking?.id ?? "nil")\n\(req2?.body ?? "")")
        let saved = await studioWaitUntil(5) { StudioStore.loadHistory(root).first { $0.id == second?.id }?.tracking == moved?.tracking }
        studioCheck("REQ-012 the record ids are saved with the operation", saved && moved?.tracking != nil)
    }

    func checkUndoRecords() async {
        session.undo(first?.id ?? "")
        _ = await idle()
        let req1After = object(feature, "REQ-001")
        studioCheck("REQ-012 Undo marks the requirement rejected with a note, and nothing is deleted",
              operation(first?.id)?.status == .undone && req1After?.front.string("status") == "rejected"
              && req1After?.body.contains("## Reverted") == true && requirements(feature).count == 3,
              "\(operation(first?.id)?.status.rawValue ?? "nil") \(req1After?.front.string("status") ?? "nil")")
        session.undo(second?.id ?? "")
        _ = await idle()
        let revertedBug = bugFile(moved?.tracking?.id)
        studioCheck("REQ-012 Undo marks the bug closed with a note, and nothing is deleted", operation(second?.id)?.status == .undone
              && revertedBug.contains("status: closed") && revertedBug.contains("## Reverted") && store.bugFiles.count == 2, revertedBug)
    }

    func checkClearStartsNewFeature() async {
        session.clearConversation()
        studioCheck("REQ-012 Clear leaves the next change without a feature", session.conversationFeature == nil)
        let next = await change("Make the fourth rule bolder", plan(".d { color: gray; }", ".d { color: gray; font-weight: bold; }"))
        let nextFeature = next?.tracking?.feature ?? ""
        studioCheck("REQ-012 Clear followed by a change makes a new feature", !nextFeature.isEmpty && nextFeature != feature
              && next?.tracking?.id == "REQ-001" && store.overviews[nextFeature]?.front.string("title") == "UI Studio: Make the fourth rule bolder",
              "\(nextFeature) \(next?.tracking?.id ?? "nil")")

        let records = store.overviews.map { $0.key + "\n" + $0.value.front.join(body: $0.value.body) }
            + store.objects.map { $0.title + "\n" + $0.front.join(body: $0.body) }
            + store.bugFiles.map { $0.lastPathComponent + "\n" + ((try? String(contentsOf: $0, encoding: .utf8)) ?? "") }
        studioCheck("REQ-012 the fake secret appears in no record", !records.isEmpty && records.allSatisfy { !$0.contains("mvfake") },
              records.first { $0.contains("mvfake") }.map { String($0.prefix(600)) } ?? "")
    }
}
