// The main Studio session: navigation, captures, export, selection tracing and recording.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

extension StudioSessionFlow {
    func checkCaptures() async {
        // Captures and their comparison (AC-19, AC-20).
        watchdog.reached("Captures and their comparison")
        let before = session.history.first { $0.beforeCapture != nil && $0.afterCapture != nil }
        if let before, let a = before.beforeCapture, let b = before.afterCapture {
            session.compare(a, b)
            _ = await studioWaitUntil(10) { session.comparison != nil }
            let comparison = session.comparison
            studioCheck("AC-20 captures of the same scenario are comparable", comparison?.reasons.isEmpty == true, comparison?.reasons.joined(separator: "; ") ?? "nil")
            studioCheck("AC-20 the difference image shows the change", comparison?.diffFile.map { fm.fileExists(atPath: $0.path) } == true
                  && (comparison?.changedRatio ?? 0) > 0)
            let capture = session.captures.first { $0.id == a }
            studioCheck("AC-19 a capture records revision, scenario and rendering", capture?.rendering.viewport.width == session.viewport.width
                  && capture?.rendering.engine.hasPrefix("WebKit") == true && capture?.scenarioId == session.scenario.id)
        } else {
            studioCheck("AC-20 a change with captures exists", false)
        }
        session.captureNow()
        _ = await idle()
        studioCheck("BUG-067 the capture notice names the scenario once", session.notice == "Saved a capture of \(session.scenario.name).",
              session.notice ?? "nil")
    }

    func checkFeatureExport() async {
        // Feature export and revalidation (AC-21, AC-22).
        watchdog.reached("Feature export and revalidation")
        let exportable = session.exportableOperations.map(\.id)
        // A change that is already made files nothing by itself: the applied and undone changes so far left no feature and
        // no bug report. A feature is made when the person exports one.
        studioCheck("applied and undone changes file no feature, requirement or bug report",
              !exportable.isEmpty && session.history.contains { $0.status == .undone } && store.overviews.isEmpty && store.bugFiles.isEmpty,
              "\(session.history.map(\.status.rawValue)) \(store.overviews.keys.sorted()) \(store.bugFiles.map(\.lastPathComponent))")
        session.exportFeature(title: "Digits in the list", summary: "Paragraph numbers as digits.", operations: exportable)
        _ = await idle()
        let package = session.packages.first
        exported = package?.featureSlug ?? "-"
        studioCheck("the export is the only feature of the project", Array(store.overviews.keys) == [exported], "\(store.overviews.keys.sorted())")
        studioCheck("AC-21 the export creates a feature with requirements", package != nil && store.objects.contains { $0.slug == exported && $0.kind == .requirement },
              session.notice ?? "")
        studioCheck("AC-21 the package has revisions, scenario, rendering, patch and checks", package?.patch.isEmpty == false && package?.checks.isEmpty == false
              && package?.rendering != nil && package?.files.isEmpty == false)
        let overview = store.overviews[exported]?.body ?? ""
        studioCheck("AC-21 the feature overview carries scenario, revisions, rendering, requests and verification",
              ["Scenario:", "Baseline code revision", "Final code revision", "Rendering:", "Use digits for the last paragraph", "Verification"]
                .allSatisfy(overview.contains), String(overview.prefix(800)))
    }

    func checkExportedRequirements() async {
        studioCheck("AC-21 each change becomes a requirement with its code changes",
              store.objects.contains { $0.slug == exported && $0.kind == .requirement && $0.body.contains("```diff") && $0.body.contains("<p>4</p>") })
        studioCheck("AC-21 the captures are attached to the feature", store.objects.contains { $0.slug == exported && $0.kind == .source })
        try? (file() + "<!-- later -->\n").write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        await session.revalidatePackages()
        studioCheck("AC-22 a later change of the files marks the package for revalidation", session.packages.first?.status == .revalidationRequired
              && session.packages.first?.changedSince == ["web/index.html"])
    }

    func checkChangeRestoresSelection() async {
        // BUG-068: a change restores the scenario first, and the restored page can be laid out differently (here a consent
        // banner comes back because storage is cleared). The change must still go to the element the person selected, never
        // to whatever now sits at its old position.
        watchdog.reached("A change goes to the selected element when the restored page is laid out differently")
        try? consentHTML.write(to: web.appendingPathComponent("consent.html"), atomically: true, encoding: .utf8)
        var consentScenario = session.scenario
        consentScenario.id = "consent"
        consentScenario.name = "Consent"
        consentScenario.route = "/consent.html"
        consentScenario.steps = []
        session.activate(consentScenario)
        _ = await idle()
        await clickElement(".accept")
        _ = await studioWaitUntil(5) { true }
        let bannerGone = await text("return String(document.querySelector('.consent') === null);")
        studioCheck("BUG-068 accepting removes the banner", bannerGone == "true", bannerGone ?? "nil")
        session.setMode(.select)
        for _ in 0..<100 {
            if await text("return document.documentElement.style.cursor;") == "crosshair" { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        await clickElement(".cta")
        _ = await studioWaitUntil(10) { session.selection?.tag.hasPrefix("button.cta") == true }
        studioCheck("BUG-068 the card's button is selected", session.selection?.tag.hasPrefix("button.cta") == true, session.selection?.tag ?? "nil")
        session.setMode(.interact)
        let editsBefore = studioAssistant.requests.filter { $0.label == "ui-studio:edit" }.count
        assistant.lock.withLock { assistant.edits = [edit("cta", "Plan with us", "Plan it with us", path: "web/consent.html")] }
        session.change("Make this button friendlier")
        _ = await idle()
        let editRequests = studioAssistant.requests.filter { $0.label == "ui-studio:edit" }
        let editPrompt = editRequests.count > editsBefore ? editRequests.last?.prompt ?? "" : ""
        studioCheck("BUG-068 the assistant is given the selected element, not the banner's button",
              editPrompt.contains("button.cta") && !editPrompt.contains("button.accept"), String(editPrompt.prefix(300)))
        studioCheck("BUG-068 the change records the selected element", session.history.last?.selection.hasPrefix("button.cta") == true,
              session.history.last?.selection ?? "nil")

        studioCheck("an applied change files no feature, requirement or bug report", session.history.last?.status == .applied
              && store.overviews.isEmpty && store.bugFiles.isEmpty,
              "\(session.history.last?.status.rawValue ?? "nil") \(store.overviews.keys.sorted()) \(store.bugFiles.map(\.lastPathComponent))")
    }

    func checkBundledChunkSource() async {
        // BUG-069: an element made by a bundled chunk is traced to its source file through the chunk's source map; a chunk
        // without a map falls back to searching for the component, offered as a candidate.
        watchdog.reached("A bundled chunk's element is traced to its source file")
        let chunks = web.appendingPathComponent("_next/static/chunks")
        try? fm.createDirectory(at: chunks, withIntermediateDirectories: true)
        try? fm.createDirectory(at: web.appendingPathComponent("src"), withIntermediateDirectories: true)
        try? chunkHTML.write(to: web.appendingPathComponent("chunk.html"), atomically: true, encoding: .utf8)
        try? chunkJS.write(to: chunks.appendingPathComponent("app_0abc._.js"), atomically: true, encoding: .utf8)
        try? cardTSX.write(to: web.appendingPathComponent("src/Card.tsx"), atomically: true, encoding: .utf8)
        let cardURL = web.appendingPathComponent("src/Card.tsx").absoluteString
        try? #"{"version":3,"sources":[],"sections":[{"offset":{"line":0,"column":0},"map":{"version":3,"sources":["\#(cardURL)"],"names":[],"mappings":"AAAA;AACA;AAIA;AACA"}}]}"#
            .write(to: chunks.appendingPathComponent("app_0abc._.js.map"), atomically: true, encoding: .utf8)
        var chunkScenario = session.scenario
        chunkScenario.id = "chunk"
        chunkScenario.name = "Chunk"
        chunkScenario.route = "/chunk.html"
        chunkScenario.steps = []
        session.activate(chunkScenario)
        _ = await idle()
        session.setMode(.select)
        for _ in 0..<100 {
            if await text("return document.documentElement.style.cursor;") == "crosshair" { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        await clickElement(".card")
        _ = await studioWaitUntil(10) { session.selection?.tag.hasPrefix("div.card") == true }
        let traced = session.selection
        studioCheck("BUG-069 the element's source file and line come from the chunk's source map",
              traced?.sourcePath == "web/src/Card.tsx" && traced?.line == 6 && traced?.mapping == .exact,
              "\(traced?.sourcePath ?? "nil"):\(traced?.line ?? -1) \(traced.map { "\($0.mapping)" } ?? "nil")")
        session.setMode(.interact)
        let unmapped = StudioSelectionContext(["rect": ["x": 0, "y": 0, "width": 10, "height": 10], "tag": "div.card", "selector": "div.card",
                                               "source": ["framework": "react", "mapping": "component", "component": "Card",
                                                          "file": "http://127.0.0.1:\(port)/_next/static/chunks/missing_0x._.js",
                                                          "generatedLine": 3, "generatedColumn": 20, "generatedOwn": true]])!
        let fallback = StudioSourceResolution.resolve(unmapped, root: root, appFolder: web, tagName: "div")
        studioCheck("BUG-069 a chunk without a usable map falls back to the component's file as a candidate",
              fallback.path == "web/src/Card.tsx" && fallback.mapping == .candidate && fallback.line == 3,
              "\(fallback.path ?? "nil"):\(fallback.line ?? -1) \(fallback.mapping)")
    }

    func checkRecording() async {
        // BUG-071: recording keeps writing steps after the application loads another page, and Reset replays them across it.
        watchdog.reached("Recording follows the application to another page")
        try? recordHTML.write(to: web.appendingPathComponent("rec.html"), atomically: true, encoding: .utf8)
        try? recordNextHTML.write(to: web.appendingPathComponent("rec-next.html"), atomically: true, encoding: .utf8)
        recordScenario = session.scenario
        recordScenario.id = "record"
        recordScenario.name = "Record"
        recordScenario.route = "/rec.html"
        recordScenario.steps = []
        session.activate(recordScenario)
        _ = await idle()
        session.setMode(.record)
        _ = await idle()
        studioCheck("BUG-071 recording starts", session.mode == .record, "\(session.mode)")
        await clickElement("#go")
        _ = await studioWaitUntil(5) { session.recordedSteps.count == 1 }
        await clickElement("#next")
        var nextPath: String?
        for _ in 0..<100 {
            nextPath = await text("return document.getElementById('q') ? location.pathname : '';")
            if nextPath == "/rec-next.html" { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        studioCheck("BUG-071 the link loads the next page", nextPath == "/rec-next.html", nextPath ?? "nil")
        _ = try? await session.call("const q = document.getElementById('q'); q.value = 'milk'; q.dispatchEvent(new Event('change', { bubbles: true })); return true;")
        await clickElement("#done")
        _ = await studioWaitUntil(5) { session.recordedSteps.count >= 4 }
        let recorded = session.recordedSteps.map { "\($0.action.rawValue) \($0.selector ?? "") \($0.text ?? "")".trimmingCharacters(in: .whitespaces) }
        studioCheck("BUG-071 the steps on the page the link loaded are recorded too",
              recorded == ["click #go", "click #next", "type #q milk", "click #done"], recorded.joined(separator: " | "))
        session.setMode(.interact)
        session.saveScenario(name: "Record trip", kind: .custom)
        session.reset()
        _ = await idle()
        let replayed = await text("return location.pathname + ' ' + (document.body.dataset.done || '');")
        studioCheck("BUG-071 Reset replays the steps across the page load", replayed == "/rec-next.html milk", replayed ?? "nil")
        studioCheck("BUG-071 the replay reports no failed step", !(session.notice ?? "").contains("restoration step failed"), session.notice ?? "")
    }

    func checkNavigateStep() async {
        // A navigate step must load the document, including the server's routing and redirects, before later steps run.
        recordScenario.steps = [StudioStep(action: .navigate, text: "/rec-next.html"),
                                StudioStep(action: .type, selector: "#q", text: "tea"),
                                StudioStep(action: .click, selector: "#done")]
        session.activate(recordScenario)
        _ = await idle()
        let navigated = await text("return location.pathname + ' ' + (document.body.dataset.done || '');")
        studioCheck("a navigate step loads the destination document before the following steps", navigated == "/rec-next.html tea", navigated ?? "nil")
    }
}
