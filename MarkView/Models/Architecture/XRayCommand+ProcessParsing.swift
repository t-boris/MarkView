import Foundation
import MarkViewCore

extension XRayCommand {
    /// The code and process explorers and the QA scenarios their steps link to.
    static let processParsers: [String: Parser] = [
        "refreshCode": { _ in .refreshCode },
        "traceCode": { p in
            guard let scope = p.string("scope"), let question = p.string("question") else { return nil }
            return .traceCode(scope: scope, question: question)
        },
        "discoverProcesses": { p in parseProcessRequest(p).map { .discoverProcesses($0.target, language: $0.language) } },
        "translateProcess": { p in parseTranslateProcess(p) },
        "traceProcess": { p in parseTraceProcess(p) },
        "processLevel": { p in parseProcessLevel(p) },
        "processSource": { p in parseProcessSource(p) },
        "setProcessStepQALink": { p in parseSetStepQALink(p) },
        "removeProcessStepQALink": { p in
            qaStep(p).map { .removeProcessStepQALink(workflowID: $0.workflowID, stepID: $0.stepID) }
        },
        "openQAScenario": { p in scenarioID(p, key: "id").map { .openQAScenario(id: $0) } }
    ]

    /// The scope a process request is about and the language it is answered in; nil when either is not one the app offers.
    private static func parseProcessRequest(_ p: XRayPayload) -> (target: ProcessTarget, language: String)? {
        let language = p.string("language") ?? ActionOutputLanguage.documentLanguage
        guard let target = ProcessTarget.parse(p.values),
              ActionOutputLanguage.options.contains(where: { $0.value == language }) else { return nil }
        return (target, language)
    }

    private static func parseTranslateProcess(_ p: XRayPayload) -> XRayCommand? {
        guard let request = parseProcessRequest(p) else { return nil }
        let scenario = p.text("scenario")
        guard !scenario.isEmpty, scenario.count <= 128, request.language != ActionOutputLanguage.documentLanguage else { return nil }
        return .translateProcess(scenario, target: request.target, language: request.language)
    }

    private static func parseTraceProcess(_ p: XRayPayload) -> XRayCommand? {
        guard let request = parseProcessRequest(p), let question = p.identifier("question", limit: 4000) else { return nil }
        return .traceProcess(question: question, target: request.target, language: request.language)
    }

    private static func parseProcessLevel(_ p: XRayPayload) -> XRayCommand? {
        let scenario = p.text("scenario")
        guard !scenario.isEmpty, scenario.count <= 128 else { return nil }
        let parent = p.string("parent")
        guard (parent?.count ?? 0) <= 96 else { return nil }
        return .processLevel(scenario: scenario, parent: parent?.isEmpty == true ? nil : parent)
    }

    private static func parseProcessSource(_ p: XRayPayload) -> XRayCommand? {
        let scenario = p.text("scenario"), node = p.text("node")
        guard !scenario.isEmpty, scenario.count <= 128, !node.isEmpty, node.count <= 96,
              let index = p.int("index"), (0..<8).contains(index) else { return nil }
        return .processSource(scenario: scenario, node: node, index: index)
    }

    /// The workflow step a QA link belongs to.
    private static func qaStep(_ p: XRayPayload) -> (workflowID: String, stepID: String)? {
        let workflowID = p.text("workflowID"), stepID = p.text("stepID")
        guard !workflowID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, workflowID.count <= 128,
              WorkflowQALinkStore.isValidStepID(stepID) else { return nil }
        return (workflowID, stepID)
    }

    /// A QA scenario id as sent (not trimmed), present and of a sensible length.
    private static func scenarioID(_ p: XRayPayload, key: String) -> String? {
        let id = p.text(key)
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, id.count <= 128 else { return nil }
        return id
    }

    private static func parseSetStepQALink(_ p: XRayPayload) -> XRayCommand? {
        guard let step = qaStep(p), let scenarioID = scenarioID(p, key: "scenarioID") else { return nil }
        return .setProcessStepQALink(workflowID: step.workflowID, stepID: step.stepID, scenarioID: scenarioID)
    }
}
