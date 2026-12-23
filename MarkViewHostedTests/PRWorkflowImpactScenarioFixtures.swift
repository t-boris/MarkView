import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The Process Explorer traces the regression repository is measured against.
enum PRImpactScenarioFixtures {
    static func checkout(root: URL) throws -> ProcessScenario {
        let allowedPaths = PRImpactRepoFixture.allowedPaths
        let checkoutGraph = ProcessGraph(
            summary: .init(title: "Checkout Flow",
                question: "How does checkout submit an order?",
                takeaway: "Validates order, computes pricing and tax, renders receipt.",
                omitted: ""),
            nodes: [
                ProcessGraph.Node(id: "submit", kind: .entry, details: .init(title: "Submit order", symbol: "CheckoutFlow.submitOrder",
                                  explanation: "Starts checkout", input: "amount", output: "total"),
                                  sources: [.init(path: "Sources/CheckoutFlow.swift", line: 4, endLine: 7, note: "Entry")]),
                ProcessGraph.Node(id: "validate", kind: .action, details: .init(title: "Validate order", symbol: "CheckoutFlow.validateOrder",
                                  explanation: "Validates amount", input: "amount", output: "checked"),
                                  sources: [.init(path: "Sources/CheckoutFlow.swift", line: 9, endLine: 11, note: "Validation")]),
                ProcessGraph.Node(id: "receipt", kind: .exit, details: .init(title: "Render receipt", symbol: "CheckoutFlow.renderReceipt",
                                  explanation: "Formats receipt header", input: "title", output: "header"),
                                  sources: [.init(path: "Sources/CheckoutFlow.swift", line: 13, endLine: 15, note: "Receipt")]),
            ],
            edges: [
                .init(id: "e1", ends: .init(from: "submit", to: "validate"), label: "Validate",
                      sources: [.init(path: "Sources/CheckoutFlow.swift", line: 5, endLine: 5, note: "Call")]),
                .init(id: "e2", ends: .init(from: "validate", to: "receipt"), label: "Render",
                      sources: [.init(path: "Sources/CheckoutFlow.swift", line: 13, endLine: 13, note: "Receipt")]),
            ],
            version: 1
        )
        let checkoutInspect = try ProcessGraphSource.inspect(checkoutGraph, root: root, allowedPaths: allowedPaths)
        var checkoutScenario = ProcessScenario(
            id: "wf-checkout",
            graph: checkoutGraph,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: checkoutInspect.signatures,
            sourceHashes: checkoutInspect.hashes
        )
        checkoutScenario.originalID = "wf-checkout"
        return checkoutScenario
    }

    static func legacy(root: URL) throws -> ProcessScenario {
        let allowedPaths = PRImpactRepoFixture.allowedPaths
        let legacyGraph = ProcessGraph(
            summary: .init(title: "Legacy Promo",
                question: "How does legacy promo apply?",
                takeaway: "Applies fixed discount.",
                omitted: ""),
            nodes: [
                ProcessGraph.Node(id: "promo-entry", kind: .entry, details: .init(title: "Apply legacy promo", symbol: "LegacyPromo.applyLegacyCode",
                                  explanation: "Applies legacy code", input: "code", output: "discount"),
                                  sources: [.init(path: "Sources/LegacyPromo.swift", line: 4, endLine: 6, note: "Promo")]),
                ProcessGraph.Node(id: "promo-done", kind: .exit, details: .init(title: "Finish promo", symbol: "LegacyPromo.applyLegacyCode",
                                  explanation: "Returns discount", input: "discount", output: "int"),
                                  sources: [.init(path: "Sources/LegacyPromo.swift", line: 5, endLine: 5, note: "Return")]),
            ],
            edges: [
                .init(id: "pe1", ends: .init(from: "promo-entry", to: "promo-done"), label: "Return",
                      sources: [.init(path: "Sources/LegacyPromo.swift", line: 5, endLine: 5, note: "Return")]),
            ],
            version: 1
        )
        let legacyInspect = try ProcessGraphSource.inspect(legacyGraph, root: root, allowedPaths: allowedPaths)
        var legacyScenario = ProcessScenario(
            id: "wf-legacy",
            graph: legacyGraph,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: legacyInspect.signatures,
            sourceHashes: legacyInspect.hashes
        )
        legacyScenario.originalID = "wf-legacy"
        return legacyScenario
    }

    /// An unverified workflow whose hash matches nothing in git history (citing lines touched by diff!)
    static func unverified() -> ProcessScenario {
        var unverifiedScenario = ProcessScenario(
            id: "wf-unverified",
            graph: ProcessGraph(
                summary: .init(title: "Unverified Workflow",
                    question: "Unverified?",
                    takeaway: "Stale",
                    omitted: ""),
                nodes: [
                    ProcessGraph.Node(id: "u1", kind: .entry, details: .init(title: "Unverified step", symbol: "CheckoutFlow.validateOrder",
                                      explanation: "Stale", input: "", output: ""),
                                      sources: [.init(path: "Sources/CheckoutFlow.swift", line: 19, endLine: 21, note: "Stale")]),
                    ProcessGraph.Node(id: "u2", kind: .exit, details: .init(title: "Done", symbol: "CheckoutFlow.validateOrder",
                                      explanation: "Done", input: "", output: ""),
                                      sources: [.init(path: "Sources/CheckoutFlow.swift", line: 20, endLine: 20, note: "Done")]),
                ],
                edges: [.init(id: "ue1", ends: .init(from: "u1", to: "u2"), label: "Next",
                              sources: [.init(path: "Sources/CheckoutFlow.swift", line: 20, endLine: 20, note: "Next")])],
                version: 1
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            signatures: [:],
            sourceHashes: ["Sources/CheckoutFlow.swift": String(repeating: "f", count: 64)]
        )
        unverifiedScenario.originalID = "wf-unverified"
        return unverifiedScenario
    }
}
