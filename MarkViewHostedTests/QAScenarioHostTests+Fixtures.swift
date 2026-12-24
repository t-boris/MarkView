import Foundation
import XCTest
@testable import MarkView

/// The scenarios, logins, scripts and plans the checks share. Each is deterministic, so a computed value is the same every time.
extension QAScenarioHostTests {
    var mainLine: String { main }
    var localBuyer: QALoginReference { QALoginReference(host: "localhost", username: "buyer") }
    var localShop: QAScenario { changed(shop()) { $0.actors[0].login = localBuyer } }

    var okScript: [String: [[String: Any]]] {
        [
            "Add a product to the cart": [move("click", "e1"), finished("The product is in the cart")],
            "Pay with a valid card": [move("fill", "e2", with: .init(text: "4242")), move("click", "e3"), finished()],
            "Open the order list": [move("navigate", with: .init(url: "/orders")), finished()],
        ]
    }

    var nativeShop: QAScenario {
        changed(localShop) { scenario in
            scenario.appKind = .nativeMacOS
            scenario.targets = [QATarget(id: "local", kind: .local, name: "Local",
                                         locations: ["shop": QALocation(application: QAApplication(bundleIdentifier: "com.example.shop", name: "Shop"))])]
            scenario.actors[0].login = nil
        }
    }

    var nativeAttached: QAScenario {
        changed(nativeShop) { scenario in
            scenario.actors = [scenario.actors[0]]
            for i in scenario.nodes.indices where scenario.nodes[i].actor != nil { scenario.nodes[i].actor = scenario.actors[0].id }
            scenario.targets[0].locations["shop"]?.application?.startupPolicy = .attach
        }
    }

    var nativeEvidenceScenario: QAScenario {
        changed(nativeShop) { $0.baseline = QACondition(kind: .state, establish: "Observe original order", verify: "Confirm identity and positions") }
    }

    var withBaseline: QAScenario {
        changed(localShop) { $0.baseline = QACondition(kind: .state, establish: "POST /api/reset", verify: "GET /api/orders is empty") }
    }

    // A baseline only a person can bring about (a snapshot restore): the run asks them and does not hand it to the page assistant.
    var manualBaseline: QAScenario {
        changed(localShop) { $0.baseline = QACondition(kind: .state, establish: "Restore the approved snapshot of the test environment", verify: "", manual: true) }
    }

    // MARK: - The plan of the shop fixture

    var buyer: QALoginReference { QALoginReference(host: "shop.example.com", username: "buyer@example.com") }

    var all: QAScenario {
        var all = shop()
        all.selectAllBranches(at: now)
        return all
    }

    var localAll: QAScenario { changed(all) { $0.actors[0].login = localBuyer } }
    var local: QAExecutionPlan { plan(localAll) }
    var production: QAExecutionPlan { plan(all, "prod") }
    var base: String { local.fingerprint }

    var declinedOnly: QAScenario {
        var declinedOnly = localAll
        declinedOnly.clearSelection(); declinedOnly.setSelected(declined, true)
        return declinedOnly
    }

    var cockpitReview: CockpitQAReview { try! CockpitQAReviewBuilder.make(scenario: all, targetID: "prod", savedLogins: [buyer, localBuyer]) }

    func plan(_ scenario: QAScenario, _ target: String? = "local", saved: Set<QALoginReference>? = nil) -> QAExecutionPlan {
        QAPlanner.make(scenario, targetID: target, savedLogins: saved ?? [buyer, localBuyer])
    }

    func ids(_ steps: [QAPreparationStep]) -> Set<String> { Set(steps.map(\.id)) }
    func problems(_ plan: QAExecutionPlan) -> Set<QAPlanProblem.Kind> { Set(plan.problems.map(\.kind)) }

    func fp(_ change: (inout QAScenario) -> Void, _ target: String? = "local") -> String { plan(changed(localAll, change), target).fingerprint }

    // MARK: - The random graphs of the layout check

    struct SeededRandom {
        var seed: UInt64
        mutating func next(_ bound: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int((seed >> 33) % UInt64(bound)) }
    }

    func randomScenario(steps count: Int, random: inout SeededRandom) -> QAScenario {
        var scenario = QAScenario(id: "r", title: "R", goal: "g", appKind: .web, apps: [QAApp(id: "app", name: "App")], actors: [QAActor(id: "a", name: "A")], start: "s0", created: now, updated: now)
        scenario.nodes = (0..<count).map { QANode(id: "s\($0)", kind: .action, title: "s\($0)") }
        for i in 1..<count {
            scenario.edges.append(QAEdge(from: "s\(random.next(i))", to: "s\(i)"))
            if random.next(3) == 0 { scenario.edges.append(QAEdge(from: "s\(random.next(i))", to: "s\(i)")) }
            if random.next(4) == 0 && i + 1 < count { scenario.edges.append(QAEdge(from: "s\(i)", to: "s\(i + 1 + random.next(count - i - 1))")) }
            if random.next(12) == 0 { scenario.edges.append(QAEdge(from: "s\(i)", to: "s\(random.next(i))")) }   // now and then a loop back
        }
        return scenario
    }

    // MARK: - What the observer heard

    static func stepName(_ event: QARunEvent) -> String {
        switch event {
        case .branchStarted: return "branch"
        case .nodeStarted: return "start"
        case .nodeFinished: return "end"
        case .branchFinished: return "done"
        default: return ""
        }
    }
}
