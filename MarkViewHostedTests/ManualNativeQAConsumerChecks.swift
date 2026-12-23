import AppKit
import Foundation
import XCTest
@testable import MarkView

/// Read-only checks of a consumer application that is already running.
extension ManualNativeQAHostTests {
    func checkReadOnlyConsumerRun(_ identifier: String) async {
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

    func diagnoseExistingConsumer(_ identifier: String) async {
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { !$0.isTerminated }
        if let application = matches.first, matches.count == 1 {
            let driver = QANativeAccessibility(pid: application.processIdentifier)
            await driver.prepare()
            await diagnose(driver)
        } else { check("existing consumer has exactly one running instance", false) }
    }

    private func diagnose(_ driver: QANativeAccessibility) async {
        do {
            let reading = try await driver.read()
            print(reading.diagnostics.summary)
            let snapshot = QANativeSnapshot.render(app: "Existing consumer", windowTitle: "Consumer", elements: reading.elements, menus: reading.menus, coverage: QANativeCoverage(omitted: reading.omitted))
            checkConsumerPanels(snapshot)
            try await checkConsumerContinuation(reading, snapshot: snapshot, driver: driver)
            printConsumerPanels(reading, snapshot: snapshot)
        } catch { check("existing consumer observation: \(error.localizedDescription)", false) }
    }

    private func checkConsumerPanels(_ snapshot: QANativeSnapshot) {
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
    }

    private func checkConsumerContinuation(_ reading: QANativeAccessibility.Reading, snapshot: QANativeSnapshot, driver: QANativeAccessibility) async throws {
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
    }

    private func printConsumerPanels(_ reading: QANativeAccessibility.Reading, snapshot: QANativeSnapshot) {
        let raw = QANativeTree.flatten(reading.elements, maxDepth: 64).nodes
        for (index, node) in raw.enumerated() where node.text == "POSITIONS" || node.name == "POSITIONS" {
            print("Consumer POSITIONS node: \(index), role=\(node.element.role), interactive=\(node.interactive), hidden=\(node.hidden), parent=\(node.parent.map(String.init) ?? "none")")
        }
        for line in snapshot.text.components(separatedBy: "\n") where line.contains("POSITIONS") { print("Consumer POSITIONS line: \(line)") }
        print("Existing consumer raw panels: \(raw.contains { $0.text == "POSITIONS" }), raw visible strikes: \(raw.contains { $0.name == "Visible strikes" })")
        for line in snapshot.text.components(separatedBy: "\n").filter({ $0.contains("inspectable") }).prefix(8) {
            print(String(line.prefix(220)))
        }
    }
}
