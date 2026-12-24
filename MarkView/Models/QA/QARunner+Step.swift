import Foundation

// End-to-End QA: one step, carried out turn by turn: look at the page, ask the assistant, do what it says.

extension QARunner {
    /// One step (or preparation task) and who carries it out where.
    struct StepContext {
        let task: QAStepTask
        let lane: Lane
        let driver: QAActorDriver
        /// Nil for preparation, which is no step of the scenario and whose effort is not counted.
        var node: String? = nil
        var actor: String? = nil
        var tally = Tally()
        /// What the branch cost before this step.
        var branchBefore = QAEffort()
        var capturePreparation: QAPreparationEvidence? = nil
        var preparationEvidence: [String] = []
    }

    /// What the turns of one step remember.
    private final class StepMemory {
        var history: [QAHistoryItem] = []
        var failedActions = 0
        var badAnswers = 0
        var chosen: [String: Int] = [:]
    }

    /// One look at the page and what tells it apart from others.
    private struct Look {
        var observation: QAObservation
        var signature: String
    }

    private enum Answer {
        case decided(QADecision)
        /// The answer could not be used; ask again.
        case unusable
        case ends(Outcome)
    }

    func perform(_ context: StepContext) async -> Outcome {
        let memory = StepMemory()
        while true {
            if let outcome = await turn(context, memory) { return outcome }
        }
    }

    /// One turn; nil to go on to the next.
    private func turn(_ context: StepContext, _ memory: StepMemory) async -> Outcome? {
        let boundary = await checkpoint(context.lane, node: context.node)
        if boundary.leavesStep { return boundary }
        let observation: QAObservation
        do { observation = try await context.driver.observe() } catch is CancellationError { return .interrupted } catch {
            return .blocked(.other, "The page could not be read: \(describe(error))")
        }
        let look = await show(observation, context)
        let decision: QADecision
        switch await ask(about: observation, context, memory) {
        case .decided(let answer): decision = answer
        case .unusable: return nil
        case .ends(let outcome): return outcome
        }
        // A response may arrive after Pause was pressed. Never execute that stale response before checking the control gate.
        let boundaryAfterAnswer = await checkpoint(context.lane, node: context.node)
        if boundaryAfterAnswer.leavesStep { return boundaryAfterAnswer }
        if case .refresh = boundaryAfterAnswer { return nil }
        return await follow(decision, look, context, memory)
    }

    /// Tells the observer what the page shows now, measuring a screen that the player had not shown before.
    private func show(_ observation: QAObservation, _ context: StepContext) async -> Look {
        context.capturePreparation?.record(observation)
        let key = context.actor ?? "setup"
        let signature = QAScreen.signature(address: observation.address, snapshot: observation.snapshot)
        let isNew = context.lane.lastScreen[key] != signature
        context.lane.lastScreen[key] = signature
        if isNew && context.node != nil { context.tally.effort.screens += 1 }
        let png = config.captureFrames ? await context.driver.screenshot() : nil
        let evidence = (isNew && context.node != nil && config.measureScreens) ? await context.driver.measure() : nil
        emit(.screen(QAScreenEvent(branch: context.lane.branch.id, node: context.node, actor: context.actor, observation: observation, isNew: isNew, png: png, evidence: evidence,
                                   stepEffort: context.tally.effort, branchEffort: context.branchBefore + context.tally.effort)))
        return Look(observation: observation, signature: signature)
    }

    private func ask(about observation: QAObservation, _ context: StepContext, _ memory: StepMemory) async -> Answer {
        do {
            let background = QAStepPrompt.Background(goal: scenario.goal, language: language, branchContext: context.lane.context,
                                                     branchPlan: QAStepPrompt.branchPlan(scenario: scenario, branch: context.lane.branch),
                                                     preparationEvidence: context.preparationEvidence)
            let prompt = QAStepPrompt.prompt(kind: scenario.appKind, task: context.task, history: memory.history, observation: observation,
                                             background: background)
            let answer = try await assistant.decide(system: QAStepPrompt.systemPrompt(scenario.appKind), prompt: prompt,
                                                    schema: QAStepPrompt.schema, isolation: self)
            let decision = try QAStepPrompt.parse(answer, kind: scenario.appKind, allowsHTTP: context.task.allowsHTTP)
            memory.badAnswers = 0
            return .decided(decision)
        } catch is CancellationError {
            return .ends(.interrupted)
        } catch is QAStepPrompt.ParseError {
            memory.badAnswers += 1
            memory.history.append(QAHistoryItem(narration: "", action: "(unusable answer)", result: "Answer again with one valid move."))
            if memory.badAnswers > config.maxBadAnswers { return .ends(.blocked(.other, "The assistant's answers could not be used.")) }
            return .unusable
        } catch {
            return .ends(.blocked(.other, "The assistant did not answer: \(describe(error))"))
        }
    }

    private func follow(_ decision: QADecision, _ look: Look, _ context: StepContext, _ memory: StepMemory) async -> Outcome? {
        let branch = context.lane.branch
        let task = context.task
        switch decision.move {
        case .done:
            if let node = context.node {
                context.lane.context.append("Step \(node) · \(task.actorName) · \(task.title)\nLast address: \(look.observation.address)\n\(QAStepPrompt.progress(memory.history))\nCompletion: \(decision.narration)")
            }
            note(branch, context.node, context.actor, task.kind == .verify ? .observation : .action, line(context.actor, decision.narration, fallback: task.kind == .verify ? "The expectation holds." : "Done."))
            return .done
        case .notMet(let reason):
            note(branch, context.node, context.actor, .observation, line(context.actor, decision.narration, fallback: reason))
            return .notMet(reason)
        case .blocked(let reason, let message):
            note(branch, context.node, context.actor, .observation, line(context.actor, decision.narration, fallback: message))
            return .blocked(reason, message)
        case .act(let action):
            // The same action on the same, unchanged page again and again is a loop; anything that moves the page on is progress.
            // A full DOM snapshot can stay identical across real scrolls. Screen grouping ignores numeric
            // changes, but the loop guard must preserve the measured position, including the end of a page.
            let repeatKey = look.signature + "|" + look.observation.positionSignature + "|" + action.summary
            let times = (memory.chosen[repeatKey] ?? 0) + 1
            memory.chosen[repeatKey] = times
            if times >= config.maxRepeats {
                return .blocked(.stepStuck, "The step is going in circles: \"\(action.summary)\" was chosen \(times) times on a page that did not change.")
            }
            note(branch, context.node, context.actor, .action, line(context.actor, decision.narration, fallback: action.summary))
            let performed = PerformedAction(action: action, narration: decision.narration, observation: look.observation)
            return await carryOut(performed, context, memory)
        }
    }

    /// Does one action on the page; nil when the step goes on.
    private func carryOut(_ chosen: PerformedAction, _ context: StepContext, _ memory: StepMemory) async -> Outcome? {
        var performed = chosen
        let action = performed.action
        var mark = await context.driver.inputMark(for: action)
        let before = config.captureInputs ? await context.driver.screenshot() : nil
        emitInput(mark, png: before, context)
        let shouldRecordWebStep = isRecorded(action)
        performed.capture = shouldRecordWebStep ? await context.driver.recordedTarget(for: action) : nil
        do {
            let outcome = try await context.driver.perform(action)
            memory.failedActions = 0
            if context.node != nil { action.addEffort(to: &context.tally.effort) }
            if shouldRecordWebStep { recordWebAction(performed, in: context) }
            memory.history.append(QAHistoryItem(narration: performed.narration, action: action.summary, result: outcome))
            return nil
        } catch is CancellationError {
            return .interrupted
        } catch {
            mark.failed = true
            emitInput(mark, png: before, context)
            return fail(performed, with: error, memory)
        }
    }

    /// Only what a person would do on a web page becomes a recorded step.
    private func isRecorded(_ action: QAAction) -> Bool {
        scenario.appKind == .web && action.kind != .http && action.kind != .inspect
    }

    private func emitInput(_ mark: QAInputMark, png: Data?, _ context: StepContext) {
        guard config.captureInputs else { return }
        emit(.input(branch: context.lane.branch.id, actor: context.actor, mark: mark, png: png))
    }

    /// Remembers a failed action; too many in a row end the step.
    private func fail(_ performed: PerformedAction, with error: Error, _ memory: StepMemory) -> Outcome? {
        let summary = performed.action.summary
        memory.failedActions += 1
        memory.history.append(QAHistoryItem(narration: performed.narration, action: summary, result: "failed: \(describe(error))"))
        guard memory.failedActions >= config.maxFailedActions else { return nil }
        return .blocked(.elementNotFound, "The action \"\(summary)\" failed \(memory.failedActions) times: \(describe(error))")
    }
}
