import AppKit
import Foundation
import XCTest
@testable import MarkView

/// A dense page: controls deep in the layout and a table read in parts.
extension ManualNativeQAHostTests {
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
            if let table = denseRef(observed.snapshot, containing: "table \"Option chain\"") {
                try await checkDenseTable(table, rows: rows, player: player)
            } else { check("dense live \(rows): table is inspectable", false) }
        } catch { check("dense live \(rows): \(error.localizedDescription)", false) }
        await player.close()
        check("dense live \(rows): attached consumer remains running", !application.isTerminated)
        application.terminate()
        for _ in 0..<40 where !application.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
        if !application.isTerminated { application.forceTerminate() }
    }

    private func denseRef(_ text: String, containing name: String) -> String? {
        for line in text.components(separatedBy: "\n") where line.contains(name) {
            if let range = line.range(of: #"\[e[0-9]+\]"#, options: .regularExpression) {
                return String(line[range].dropFirst().dropLast())
            }
        }
        return nil
    }

    private func checkDenseTable(_ table: String, rows: Int, player: QANativeActor) async throws {
        var invalidOffset = ""
        do { _ = try await player.perform(QAAction(kind: .inspect, ref: table, amount: -1)) }
        catch { invalidOffset = error.localizedDescription }
        check("dense live: invalid continuation is rejected", invalidOffset.contains("offset"))
        _ = try await player.perform(QAAction(kind: .inspect, ref: table))
        var region = try await player.observe()
        check("dense live \(rows): scoped table exposes price pointer refs", region.snapshot.contains("] cell \"1.20\""))
        if let price = denseRef(region.snapshot, containing: "] cell \"1.20\"") {
            try await clickDensePrice(price, rows: rows, player: player)
        } else { check("dense live \(rows): price is a native pointer target", false) }
        region = try await player.observe()
        if rows == 96, let page = denseRef(region.snapshot, containing: "table \"Option chain\"") {
            check("dense live: first page does not pretend later rows were read", !region.snapshot.contains("row-48"))
            _ = try await player.perform(QAAction(kind: .inspect, ref: page, amount: 48))
            let later = try await player.observe()
            check("dense live: continuation reaches later rows", later.snapshot.contains("row-48"))
        }
        _ = try await player.perform(QAAction(kind: .inspect))
        let whole = try await player.observe()
        check("dense live \(rows): return restores panel controls", whole.snapshot.contains("button \"Positions\""))
    }

    private func clickDensePrice(_ price: String, rows: Int, player: QANativeActor) async throws {
        _ = try await player.perform(QAAction(kind: .click, ref: price))
        let clicked = try await player.observe()
        check("dense live \(rows): real cell click runs the web handler", clicked.snapshot.contains("Selected row 1"))
        if let chain = denseRef(clicked.snapshot, containing: "table \"Option chain\"") {
            _ = try await player.perform(QAAction(kind: .inspect, ref: chain))
        }
    }
}
