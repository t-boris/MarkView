import Foundation
import os
import XCTest
@testable import MarkView

final class QAScenarioHostTests: XCTestCase {
    /// The run of the shop fixture that passes; several checks read the same record.
    lazy var passingRun: RunSetup = self.runScenario(RunOptions(script: self.okScript))

    func testScenarioAndRunnerRules() throws {
        checkBranches()
        checkSelection()
        checkRunnability()
        checkScenarioFile()
        checkVerdicts()
        checkRunRecord()
        try checkStore()
        checkGeneration()
        checkEditing()
        checkLayout()
        checkApplications()
        checkApplicationGeneration()
        checkBaselineGeneration()
        checkRandomLayouts()
        try checkGenerator()
        try checkPlan()
        checkGate()
        checkStepAnswers()
        checkStepPrompt()
        checkCredentials()
        checkPassingRun()
        checkBranchDataPreparation()
        checkNativeRun()
        checkToldRun()
        checkRestartAndPause()
        checkScreenReview()
        checkStepFailures()
        checkUnusableActions()
        checkPreparation()
        checkConditionsAndGate()
        checkCopies()
        try checkAttachments()
        checkTriage()
        checkDiscoveryAndSummary()
    }

    func check(_ name: String, _ condition: Bool, line: UInt = #line) {
        XCTAssertTrue(condition, name, line: line)
    }
    let now = Date(timeIntervalSince1970: 1_790_000_000)

    func shop() -> QAScenario {
        QAScenario(
        id: "checkout", title: "Checkout with a card", goal: "A buyer pays and the seller sees the order", appKind: .web,
        apps: [QAApp(id: "shop", name: "Shop")],
        targets: [
            QATarget(id: "local", kind: .local, name: "Local", locations: ["shop": QALocation(url: "http://localhost:3000")]),
            QATarget(id: "prod", kind: .production, name: "Production", locations: ["shop": QALocation(url: "https://shop.example.com")]),
        ],
        actors: [
            QAActor(id: "buyer", name: "Buyer", login: QALoginReference(host: "shop.example.com", username: "buyer@example.com")),
            QAActor(id: "seller", name: "Seller", createTestAccount: true),
        ],
        nodes: [
            QANode(id: "n1", kind: .action, title: "Add a product to the cart", detail: "Open the shop and add the first product", actor: "buyer", changesData: .no),
            QANode(id: "n2", kind: .action, title: "Pay with a valid card", detail: "Pay with the test card", actor: "buyer", changesData: .yes),
            QANode(id: "n3", kind: .check, title: "Confirmation is shown", detail: "The order confirmation is shown", actor: "buyer"),
            QANode(id: "n4", kind: .action, title: "Open the order list", detail: "Open the orders page", actor: "seller", changesData: .no),
            QANode(id: "n5", kind: .check, title: "The order is listed", detail: "The new order is in the list", actor: "seller"),
            QANode(id: "a1", kind: .alternative, title: "Card is declined", detail: "The bank declines the card", actor: "buyer", changesData: .yes,
                   condition: QACondition(kind: .data, establish: "Use the decline test card", verify: "The card field holds the decline test card")),
            QANode(id: "c1", kind: .check, title: "Decline message", detail: "A decline message is shown", actor: "buyer"),
            QANode(id: "f1", kind: .failure, title: "Payment is slow", detail: "The payment request takes eight seconds", actor: "buyer",
                   condition: QACondition(kind: .delay, establish: "Delay the payment request by 8 s", verify: "The delayed request was seen",
                                          fault: QAFault(urlPattern: "/api/pay", mode: .delay, milliseconds: 8000))),
            QANode(id: "c2", kind: .check, title: "Waiting indicator", detail: "A waiting indicator is shown", actor: "buyer"),
        ],
        edges: [
            QAEdge(from: "n1", to: "n2"), QAEdge(from: "n2", to: "n3"), QAEdge(from: "n3", to: "n4"), QAEdge(from: "n4", to: "n5"),
            QAEdge(from: "n1", to: "a1", label: "declined"), QAEdge(from: "a1", to: "c1"),
            QAEdge(from: "n2", to: "f1", label: "slow"), QAEdge(from: "f1", to: "c2"),
        ],
        start: "n1", created: now, updated: now)
    }

    func changed(_ scenario: QAScenario, _ change: (inout QAScenario) -> Void) -> QAScenario {
        var copy = scenario
        change(&copy)
        return copy
    }

    func kinds(_ scenario: QAScenario) -> Set<QAProblem.Kind> { Set(scenario.problems().map(\.kind)) }

    /// Twelve forks that each close again: 37 steps and 4096 lines from the start.
    var ladder: QAScenario {
        var ladder = QAScenario(id: "ladder", title: "Ladder", goal: "g", appKind: .web, apps: [QAApp(id: "app", name: "App")], actors: [QAActor(id: "a", name: "A")], start: "s", created: now, updated: now)
        ladder.nodes.append(QANode(id: "s", kind: .action, title: "start"))
        var previous = "s"
        for i in 0..<12 {
            for name in ["x\(i)", "y\(i)", "j\(i)"] { ladder.nodes.append(QANode(id: name, kind: .action, title: name)) }
            ladder.edges += [QAEdge(from: previous, to: "x\(i)"), QAEdge(from: previous, to: "y\(i)"), QAEdge(from: "x\(i)", to: "j\(i)"), QAEdge(from: "y\(i)", to: "j\(i)")]
            previous = "j\(i)"
        }
        return ladder
    }

    let main = "n1>n2>n3>n4>n5", slow = "n1>n2>f1>c2", declined = "n1>a1>c1"

    func runAsync<T>(_ body: @escaping () async throws -> T) -> Result<T, Error> {
        let done = expectation(description: "The asynchronous call ended")
        var outcome: Result<T, Error> = .failure(CancellationError())
        Task { do { outcome = .success(try await body()) } catch { outcome = .failure(error) }; done.fulfill() }
        // An assistant call reports its start and end on the main actor, so the main run loop has to turn while this waits.
        wait(for: [done], timeout: 60)
        return outcome
    }
}
