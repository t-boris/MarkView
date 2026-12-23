import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Saved snapshots, the decoded assistant answer and the payload for the web page.
extension CodeArchitectureChecks {
    private var encoder: JSONEncoder {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    mutating func checkPersistence(sequences: CodeArchitectureSequences, untraced: CodeArchitectureModel,
                                   coverage: CodeArchitectureCoverageResult, accepted: CodeArchitectureModel) throws {
        snapshot.codeSequences = [sequences.manual, sequences.traced]
        snapshot.codeModel = untraced
        snapshot.codeCoverage = coverage.skipped
        let encoded = try encoder.encode(snapshot)
        try checkSnapshotWithoutCodeDecodes(encoded)
        try checkSnapshotBeforeScenariosDecodes(encoded)
        let restored = try decoder.decode(ArchitectureSnapshot.self, from: encoded)
        checkRestoredSequences(restored, traced: sequences.traced, accepted: accepted, untraced: untraced)
        checkRestoredCoverage(restored, coverage: coverage)
    }

    private func checkSnapshotWithoutCodeDecodes(_ encoded: Data) throws {
        var old = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        old.removeValue(forKey: "codeSequences"); old.removeValue(forKey: "codeModel"); old.removeValue(forKey: "codeCoverage")
        let legacy = try? decoder.decode(ArchitectureSnapshot.self, from: JSONSerialization.data(withJSONObject: old))
        check(legacy != nil && legacy?.codeCoverage == nil, "pre-Code snapshots still decode, without a coverage report")
    }

    private func checkSnapshotBeforeScenariosDecodes(_ encoded: Data) throws {
        var beforeScenarios = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        beforeScenarios["codeSequences"] = (beforeScenarios["codeSequences"] as! [[String: Any]]).map { sequence in
            var copy = sequence
            copy.removeValue(forKey: "auto"); copy.removeValue(forKey: "citedPaths"); copy.removeValue(forKey: "citedSignatures")
            return copy
        }
        var oldModel = beforeScenarios["codeModel"] as! [String: Any]
        oldModel.removeValue(forKey: "scenarios"); oldModel.removeValue(forKey: "scenarioNotes")
        oldModel.removeValue(forKey: "tracedSignature"); oldModel.removeValue(forKey: "traceNotes")
        beforeScenarios["codeModel"] = oldModel
        let preScenario = try? decoder.decode(ArchitectureSnapshot.self, from: JSONSerialization.data(withJSONObject: beforeScenarios))
        checkDecodedAsManualTraces(preScenario)
    }

    private func checkDecodedAsManualTraces(_ preScenario: ArchitectureSnapshot?) {
        check(preScenario?.codeSequences?.map(\.auto) == [false, false] && preScenario?.codeSequences?.allSatisfy { $0.citedPaths.isEmpty && $0.citedSignatures.isEmpty } == true
              && preScenario?.codeModel?.scenarios == nil && preScenario?.codeModel?.scenarioNotes == nil
              && preScenario?.codeModel?.tracedSignature == nil && preScenario?.codeModel?.traceNotes == nil,
              "sequences and models saved before scenarios decode as manual traces without scenarios or trace records")
    }

    private func checkRestoredSequences(_ restored: ArchitectureSnapshot, traced: CodeSequence, accepted: CodeArchitectureModel,
                                        untraced: CodeArchitectureModel) {
        let notes = accepted.scenarioNotes ?? []
        check(restored.codeModel?.components.count == 5 && restored.codeSequences?.count == 2, "model and sequences survive snapshot encoding")
        check(restored.codeSequences?.map(\.auto) == [false, true] && restored.codeSequences?[1].citedPaths == traced.citedPaths
              && restored.codeSequences?[1].citedSignatures == traced.citedSignatures
              && restored.codeModel?.scenarios == accepted.scenarios && restored.codeModel?.scenarioNotes == notes
              && restored.codeModel?.tracedSignature == "sig1" && restored.codeModel?.traceNotes == untraced.traceNotes,
              "the automatic flag, cited files, scenarios and the trace record survive snapshot encoding")
    }

    private func checkRestoredCoverage(_ restored: ArchitectureSnapshot, coverage: CodeArchitectureCoverageResult) {
        let skipped = coverage.skipped, skips = coverage.skips
        check(restored.codeCoverage.map { $0.languages == skipped.languages && $0.reasons == skipped.reasons && $0.skipped == skips && $0.version == skipped.version } == true,
              "the coverage report survives snapshot encoding")
    }

    func reading(text: String, structured: Any? = nil) -> (model: CodeArchitectureModel?, unusable: Bool, malformed: Bool) {
        do { return (try CodeArchitecture.decode(CLICompletion.Result(text: text, structured: structured, inputTokens: 0, outputTokens: 0, costUSD: nil)), false, false) }
        catch DiagramAI.Failure.unusable { return (nil, true, false) }
        catch { return (nil, false, true) }
    }

    func checkAnswerDecoding() throws {
        var answered = model
        answered.analyzedAt = nil
        let modelJSON = String(decoding: try JSONEncoder().encode(answered), as: UTF8.self)
        check(reading(text: "```json\n\(modelJSON)\n```").model?.components.count == 5, "AR-26: the code analysis reads the model from a fenced block in the text")
        check(reading(text: "Here it is: \(modelJSON) Done.").model?.name == "Order shop", "AR-26: the code analysis reads the model from the braces in the text")
        check(reading(text: "", structured: try JSONSerialization.jsonObject(with: Data(modelJSON.utf8))).model?.components.count == 5, "AR-26: the code analysis reads the model from the structured answer")
        check(reading(text: "I could not analyse this project.").unusable, "AR-26: an answer with no JSON object is unusable, as before")
        check(reading(text: "{\"name\": 1}").malformed, "AR-26: an object that is not a model reports its decoding problem")
    }

    mutating func payload(withSymbols: ArchitectureSnapshot, mermaid: String) throws -> String {
        snapshot.views.append(CodeArchitecture.view(withSymbols))
        let payload: [String: Any] = ["root": fixture.path, "snapshot": try JSONSerialization.jsonObject(with: encoder.encode(snapshot)),
                                    "codeSequenceDiagrams": [mermaid, mermaid], "busy": false, "filters": [], "prSources": []]
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: CodeArchitecture.schema))
        XCTAssertFalse(CodeArchitecture.prompt(root: fixture, files: paths).isEmpty)
        return String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    }
}
