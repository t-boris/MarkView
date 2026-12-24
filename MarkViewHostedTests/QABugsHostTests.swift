import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testQABugMappingAndFiling() async {
        await QABugChecks().run()
    }
}

// Checks for MarkView/Models/QA/QABugs.swift and QABugFiler.swift (feature end-to-end-qa, DEC-010), using the app test host.
// The mapping is checked on plain values; the filer on a fake sink; one check files into a real folder through BugReportWriter and
// reads it back with QABugIndex, as the project's bug folder is. Temp folders only.
final class QABugChecks {
    /// The candidates the mapping checks look at, made from one run with every kind of outcome.
    struct MappedBugs {
        var list: [QABugCandidate]
        var main: QABugCandidate
        var declined: QABugCandidate
        var slow: QABugCandidate
        var defect: QABugCandidate
        var stale: QABugCandidate
    }

    func check(_ message: String, _ condition: Bool, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let started = Date(timeIntervalSince1970: 1_789_999_000)

    let mainBranch = "n1>n2>n3>n4>n5"
    let declinedBranch = "n1>a1>c1"
    let slowBranch = "n1>n2>f1>c2"

    func shop() -> QAScenario {
        QAScenario(
            id: "checkout", title: "Checkout with a card", goal: "A buyer pays and the seller sees the order", appKind: .web,
            apps: [QAApp(id: "shop", name: "Shop"), QAApp(id: "admin", name: "Admin")],
            targets: [
                QATarget(id: "local", kind: .local, name: "Local", locations: [
                    "shop": QALocation(url: "http://localhost:3000/?token=SECRET#frag"),
                    "admin": QALocation(url: "https://user:pw@admin.example.com/panel"),
                ]),
                QATarget(id: "prod", kind: .production, name: "Production", locations: ["shop": QALocation(url: "https://shop.example.com")]),
            ],
            actors: [QAActor(id: "buyer", name: "Buyer", app: "shop"), QAActor(id: "seller", name: "Seller", app: "admin")],
            nodes: [
                QANode(id: "n1", kind: .action, title: "Add a product to the cart", detail: "Open the shop and add the first product", actor: "buyer"),
                QANode(id: "n2", kind: .action, title: "Pay with a valid card", detail: "Pay with the test card", actor: "buyer"),
                QANode(id: "n3", kind: .check, title: "Confirmation is shown", detail: "The order confirmation is shown", actor: "buyer"),
                QANode(id: "n4", kind: .action, title: "Open the order list", detail: "Open the orders page", actor: "seller"),
                QANode(id: "n5", kind: .check, title: "The order is listed", detail: "The new order is in the list", actor: "seller"),
                QANode(id: "a1", kind: .alternative, title: "Card is declined", detail: "The bank declines the card", actor: "buyer"),
                QANode(id: "c1", kind: .check, title: "Decline message", detail: "A decline message is shown", actor: "buyer"),
                QANode(id: "f1", kind: .failure, title: "Payment is slow", detail: "The payment request takes eight seconds", actor: "buyer"),
                QANode(id: "c2", kind: .check, title: "Waiting indicator", detail: "A waiting indicator is shown", actor: "buyer"),
            ],
            edges: [
                QAEdge(from: "n1", to: "n2"), QAEdge(from: "n2", to: "n3"), QAEdge(from: "n3", to: "n4"), QAEdge(from: "n4", to: "n5"),
                QAEdge(from: "n1", to: "a1"), QAEdge(from: "a1", to: "c1"), QAEdge(from: "n2", to: "f1"), QAEdge(from: "f1", to: "c2"),
            ],
            start: "n1", created: now, updated: now)
    }

    func result(_ branch: String, _ verdict: QACheckVerdict) -> QACheckResult {
        QACheckResult(branch: branch, verdict: verdict, nodesMet: [], startedAt: started, finishedAt: now)
    }

    func run(id: String = "20261109-101500-ab12", selected: [String] = ["n1>n2>n3>n4>n5", "n1>a1>c1", "n1>n2>f1>c2"], _ results: [QACheckResult]) -> QARunRecord {
        var record = QARunRecord(id: id, scenarioID: "checkout", targetID: "local", targetKind: .local, selected: selected, startedAt: started, finishedAt: now)
        for item in results { record.record(item) }
        return record
    }

    var failedMain: QACheckResult { result(mainBranch, QACheckVerdict(outcome: .failed, reason: "The confirmation is not shown after payment", node: "n3")) }
    var blockedDeclined: QACheckResult { result(declinedBranch, QACheckVerdict(outcome: .blocked, reason: "The application did not start in 30 s", node: "a1", blockReason: .launchFailed)) }
    var interruptedSlow: QACheckResult { result(slowBranch, QACheckVerdict(outcome: .interrupted, reason: "Stopped from the run window", interruption: .stoppedByUser)) }

    var mixed: QARunRecord { run([failedMain, blockedDeclined, interruptedSlow]) }

    /// Where a finding was made: the scenario step, or the application when it has no step.
    struct FindingPlace {
        var node: String?
        var app: String?
    }

    struct FindingGrade {
        var kind: QAFindingKind
        var severity: QAFindingSeverity
    }

    /// Whether the finding is a defect, and the recorded picture and time that show it.
    struct FindingProof {
        var isDefect: Bool
        var frame: String?
        var time: Double?
    }

    func finding(_ id: String, _ place: FindingPlace, _ grade: FindingGrade, _ title: String, _ proof: FindingProof) -> QAFinding {
        QAFinding(id: id, node: place.node, app: place.app, kind: grade.kind, severity: grade.severity, title: title, detail: "Detail of \(title)", proposal: "Proposal for \(title)",
                  isDefect: proof.isDefect, frame: proof.frame, time: proof.time)
    }

    var confirmDefect: QAFinding { finding("f1", .init(node: "n3"), .init(kind: .defect, severity: .high), "Confirm button does nothing", .init(isDefect: true, frame: "frames/0003.png", time: 12.5)) }
    var cardSuggestion: QAFinding { finding("f2", .init(node: "n2"), .init(kind: .layout, severity: .medium), "Card field is cramped", .init(isDefect: false, frame: "frames/0002.png")) }
    var wordingSuggestion: QAFinding { finding("f3", .init(node: "c1"), .init(kind: .wording, severity: .low), "Decline wording is vague", .init(isDefect: false)) }
    var ordersDefect: QAFinding { finding("f4", .init(node: nil, app: "admin"), .init(kind: .defect, severity: .low), "Orders list shows stale counts", .init(isDefect: true, frame: "../outside.png")) }
    var allFindings: [QAFinding] { [confirmDefect, cardSuggestion, wordingSuggestion, ordersDefect] }

    let runFolder = URL(fileURLWithPath: "/tmp/qa-runs/20261109-101500-ab12", isDirectory: true)
    let videoPath = ".dde/qa/runs/20261109-101500-ab12/run.mp4"

    func drafts(_ selectedRecord: QARunRecord? = nil, findings selectedFindings: [QAFinding]? = nil, video selectedVideo: String? = "__default_fixture_video__", folder selectedFolder: URL? = URL(fileURLWithPath: "/__default_fixture_folder__")) -> [QABugCandidate] {
        let record = selectedRecord ?? mixed
        let findings = selectedFindings ?? allFindings
        let video = selectedVideo == "__default_fixture_video__" ? videoPath : selectedVideo
        let folder = selectedFolder?.path == "/__default_fixture_folder__" ? runFolder : selectedFolder
        let videos = video.map { path in Dictionary(record.selected.map { ($0, QABugVideo(path: path)) }, uniquingKeysWith: { first, _ in first }) } ?? [:]
        return QABugDrafts.drafts(run: record, scenario: shop(), findings: findings, media: QABugMedia(videos: videos, runFolder: folder), now: now)
    }

    func candidate(_ list: [QABugCandidate], branch: String) -> QABugCandidate? { list.first { $0.branch == branch } }
    func candidate(_ list: [QABugCandidate], finding id: String) -> QABugCandidate? { list.first { $0.findingID == id } }

    /// True when every part appears in the text, each after the one before.
    func inOrder(_ text: String, _ parts: [String]) -> Bool {
        var from = text.startIndex
        for part in parts {
            guard let range = text.range(of: part, range: from..<text.endIndex) else { return false }
            from = range.upperBound
        }
        return true
    }

    func lines(_ text: String) -> [String] { text.components(separatedBy: "\n") }

    func tempFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qa-bugs-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func isCreated(_ result: QAFilingResult) -> Bool { if case .created = result.status { return true } else { return false } }
    func isAlreadyFiled(_ result: QAFilingResult) -> Bool { if case .alreadyFiled = result.status { return true } else { return false } }
    func isFailed(_ result: QAFilingResult) -> Bool { if case .failed = result.status { return true } else { return false } }

    func run() async {
        checkMapping()
        await checkFiler()
        await checkPictures()
        await checkDiskFiles()
        await checkTriage()
        checkBranchVideos()
    }
}
