import Foundation

// End-to-End QA: the web actions of a run as recorded steps, with secrets taken out, for the regression export and replay.

/// An action on a web page, why it was chosen, what the page showed then and where its target is.
struct PerformedAction {
    var action: QAAction
    var narration: String
    var observation: QAObservation
    var capture: QARecordedTargetCapture? = nil
}

/// What a recorded step keeps of an action's input; secrets are replaced by the name of an environment variable.
private struct QARecordedInput {
    var value = ""
    var kind: QARecordedValueKind = .plain
    var envVarName: String? = nil
    var direction = "down"
    var amount = 0
    var redacted = false

    static func sanitized(_ text: String, isSecretField: Bool, fieldName: String?) -> QARecordedInput {
        let sanitized = QASecretGuard.sanitizeInputValue(text, isSecretField: isSecretField, fieldName: fieldName)
        return QARecordedInput(value: sanitized.value, kind: sanitized.kind, envVarName: sanitized.envVarName, redacted: sanitized.redacted)
    }

    /// Nil for an action that is not recorded.
    static func of(_ action: QAAction, capture: QARecordedTargetCapture?) -> QARecordedInput? {
        var input = QARecordedInput()
        switch action.kind {
        case .fill:
            return sanitized(action.text, isSecretField: capture?.isSecretField == true, fieldName: capture?.fieldName)
        case .click:
            if capture?.isFileInput == true {
                input.kind = .fileUpload
                input.value = QATestImage.fileName
            }
        case .navigate:
            let scrubbed = QASecretGuard.scrubURL(action.url)
            input.value = scrubbed.url
            input.redacted = scrubbed.redacted
        case .select, .key:
            return sanitized(action.text, isSecretField: false, fieldName: nil)
        case .scroll:
            input.direction = action.direction.isEmpty ? "down" : action.direction
        case .wait:
            input.amount = action.amount
        case .inspect, .http:
            return nil
        }
        return input
    }

    /// What the step says it does: the assistant's words unless they carry a secret.
    func description(of performed: PerformedAction) -> String {
        let narration = performed.narration
        let summary = performed.action.summary
        if !narration.isEmpty && QASecretGuard.detectLeakedSecrets(in: narration).isEmpty { return narration }
        if redacted || !QASecretGuard.detectLeakedSecrets(in: summary).isEmpty { return redactedDescription(of: performed) }
        return narration.isEmpty ? summary : narration
    }

    private func redactedDescription(of performed: PerformedAction) -> String {
        switch performed.action.kind {
        case .fill: return "Fill \(performed.capture?.locator?.summary ?? "field") from $\(envVarName ?? "QA_SECRET")"
        case .navigate: return "open \(value)"
        case .select: return "Select option"
        case .key: return "Press key"
        default: return performed.action.summary
        }
    }
}

extension QARunner {
    func recordInitialNavigation(branch: QABranch, actor: String?, app: QAApp, address: String) {
        let scrubbed = QASecretGuard.scrubURL(address)
        guard !scrubbed.url.isEmpty else { return }
        let alreadyRecorded = recordedSteps.contains {
            $0.branch == branch.id && $0.kind == .navigate && $0.node == nil && $0.value == scrubbed.url
        }
        guard !alreadyRecorded else { return }
        recordedSteps.append(QARecordedStep(
            id: "rec-\(recordedSteps.count + 1)",
            time: max(0, now().timeIntervalSince(startedAt)),
            branch: branch.id,
            node: nil,
            actor: actor,
            app: app.id,
            kind: .navigate,
            description: app.name.isEmpty ? "Open application" : "Open \(app.name)",
            pageURL: scrubbed.url,
            value: scrubbed.url,
            secretRedacted: scrubbed.redacted,
            changesData: .no,
            source: .recorded
        ))
    }

    func recordWebAction(_ performed: PerformedAction, in context: StepContext) {
        let capture = performed.capture
        let rawPageURL = (capture?.pageURL.isEmpty == false ? capture?.pageURL : nil) ?? performed.observation.address
        let scrubbedPage = QASecretGuard.scrubURL(rawPageURL)
        guard let input = QARecordedInput.of(performed.action, capture: capture) else { return }
        let node = context.node
        recordedSteps.append(QARecordedStep(
            id: "rec-\(recordedSteps.count + 1)",
            time: max(0, now().timeIntervalSince(startedAt)),
            branch: context.lane.branch.id,
            node: node,
            actor: context.actor,
            app: node.flatMap { scenario.node($0).flatMap { scenario.appID(of: $0) } },
            kind: performed.action.kind,
            description: input.description(of: performed),
            pageURL: scrubbedPage.url,
            locator: capture?.locator,
            value: input.value,
            valueKind: input.kind,
            envVarName: input.envVarName,
            direction: input.direction,
            amount: input.amount,
            secretRedacted: scrubbedPage.redacted || input.redacted,
            changesData: dataChange(of: context),
            source: .recorded
        ))
    }

    private func dataChange(of context: StepContext) -> QADataChange {
        if let node = context.node, let scenarioNode = scenario.node(node) {
            return scenarioNode.kind == .check ? .no : scenarioNode.changesData
        }
        return plan.preparation.first(where: { $0.id == context.task.id })?.kind == .createAccount ? .yes : .no
    }
}
