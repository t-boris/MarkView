import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

final class ResearchMapTranslationHostTests: XCTestCase {
    func testTranslation() {
        let suite = ResearchMapTranslationSuite()
        suite.run()
        print("Research map translation hosted checks: \(suite.checks)")
        XCTAssertEqual(suite.failures, 0)
    }
}

/// The checks of `ResearchMapTranslation` over a hand-built map and a fake translator.
final class ResearchMapTranslationSuite {
    typealias M = ResearchMap
    typealias T = ResearchMapTranslation
    typealias Broken = (problems: [T.Problem], map: M, applied: T.Applied)

    private(set) var failures = 0
    private(set) var checks = 0

    let flowSource = """
    %%INTERACTIVE
    flowchart LR
    classDef service fill:#4ec9b026,stroke:#4ec9b0,stroke-width:1.5px
    subgraph g1["Edge layer"]
      gw["API gateway"]:::service
    end
    auth["Auth service"]:::service
    db["User store"]:::service
    gw -->|validates token| auth
    auth -->|reads user| db
    %% src gw Sources/Gateway.swift
    %% note gw Entry point of every request
    """
    let sequenceSource = """
    sequenceDiagram
    participant p0 as Client
    participant p1 as Auth service
    p0->>p1: 1. send credentials
    p1-->>p0: 2. return token
    Note over p0,p1: the token expires in 10 minutes
    loop every request
    p0->>p1: 3. refresh
    end
    """
    func fenced(_ source: String) -> String { "```mermaid\n" + source + "\n```" }

    var hand = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var nFlow = ""
    var nSeq = ""
    var nImg = ""
    var nEmpty = ""
    var allIDs: [String] = []
    var handBefore: [String] = []
    var handDescriptions: [String] = []
    var handAnswer = T.Answer(title: nil, question: nil, nodes: [])
    var handTranslated = ResearchMap.new(id: "", question: "", created: "", targets: [], attachments: [])
    var handApplied: T.Applied!
    var url: Broken!

    func check(_ name: String, _ condition: Bool) {
        checks += 1
        if !condition { failures += 1; print("FAIL \(name)") }
    }

    func run() {
        buildHandMap()
        checkBatches()
        checkRequest()
        checkRequestSchema()
        checkAnswerShapes()
        checkAnswerFieldShapes()
        checkAnswerFailures()
        prepareHandTranslation()
        checkPerfectAnswerApplies()
        checkPerfectTranslationContent()
        checkAnswerDoesNotInvent()
        checkRealMap()
        checkMissingNode()
        checkUnknownNodes()
        checkChangedAddresses()
        checkChangedCodeAndEvidence()
        checkLostFieldsAndRepairTargets()
        checkMermaidStructureLoss()
        checkDamagedOneOfTwoBlocks()
        checkFlowchartSkeleton()
        checkOtherDiagramSkeletons()
        checkUntranslatedWarnings()
        checkMapTitle()
        checkRepairHelpers()
        checkTranslatedFileNames()
        checkBackupAndPlainNames()
        checkLanguageCodes()
        checkUnknownLanguages()
        checkOfferedLanguages()
    }
}
