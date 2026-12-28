import Foundation

/// Reading the output of a start that did not come up, and doing what it asks for (BUG-184).
extension StudioSession {
    /// Reads what the output of the failed start asks for and does it. Returns the target to start again, or nil with the
    /// reason shown: the output asks for nothing MarkView can do, it needs the person, or the steps did not help.
    func followOutput(of failed: StudioStartAdvice.Failure, target: WebAppTarget, attempts: inout [StudioStartAdvice.Attempt]) async -> WebAppTarget? {
        var failure = failed
        while true {
            // A server that still runs is ended: what it asks for is done before it starts again.
            await stopOwnedServer()
            guard !closed, !Task.isCancelled else { return nil }
            guard attempts.count < StudioStartAdvice.maxReadings else {
                return giveUp(failure, "What its output asked for was done \(attempts.count) times and the server still does not start.")
            }
            let reading: StudioStartAdvice.Reading?
            if let known = failure.reading {
                reading = known
            } else {
                reading = await readStartOutput(failure, target: target, attempts: attempts)
            }
            guard !closed, !Task.isCancelled else { return nil }
            switch reading {
            case nil:
                return giveUp(failure, "See its output below.")
            case .wait(let reason):
                return giveUp(failure, reason.isEmpty ? "See its output below." : reason)
            case .person(let reason):
                sessionLog.add(.notice, problem: true, "The server needs you: \(reason)")
                set(.failed, "\(failure.message) It needs you: \(reason)")
                return nil
            case .run(let commands, let answered, let reason):
                // The command that was tried, named again, is no other way to start.
                let start = answered == target.command ? nil : answered
                let step = StudioStartAdvice.Attempt(commands: commands, start: start, result: "")
                guard !commands.isEmpty || start != nil else { return giveUp(failure, reason.isEmpty ? "See its output below." : reason) }
                if let refused = (commands + [start].compactMap { $0 }).first(where: { StudioStartAdvice.refusal(of: $0) != nil }) {
                    let why = StudioStartAdvice.refusal(of: refused) ?? ""
                    sessionLog.add(.notice, problem: true, "The output asks for `\(refused)`; MarkView does not run it by itself: \(why).")
                    set(.failed, "\(failure.message) Its output asks for `\(refused)`, which MarkView does not run by itself (\(why)). "
                        + "Run it yourself, then try again.")
                    return nil
                }
                guard !attempts.contains(where: { $0.commands == step.commands && $0.start == step.start }) else {
                    return giveUp(failure, "What its output asks for (\(Self.named(step))) was done already and did not help.")
                }
                sessionLog.add(.notice, "The output of `\(failure.command)` asks for \(Self.named(step))." + (reason.isEmpty ? "" : " " + reason))
                switch await run(step, reason: reason, target: target) {
                case .done:
                    attempts.append(StudioStartAdvice.Attempt(commands: commands, start: start, result: "done; the server was started again and did not come up"))
                    var next = target
                    if let start {
                        next.command = start
                        next.script = nil
                        next.ports = WebAppPreview.explicitPorts(in: start) + target.ports.filter { !WebAppPreview.explicitPorts(in: start).contains($0) }
                        self.target = next
                    }
                    set(.starting, "Starting `\(next.command)` in \(next.label)")
                    return next
                case .failed(let stepFailure):
                    attempts.append(StudioStartAdvice.Attempt(commands: commands, start: start, result: stepFailure.message))
                    failure = stepFailure
                case .shown:
                    return nil
                }
            }
        }
    }

    /// The assistant's reading of the output; nil when it did not answer in a form MarkView can read.
    func readStartOutput(_ failure: StudioStartAdvice.Failure, target: WebAppTarget, attempts: [StudioStartAdvice.Attempt]) async -> StudioStartAdvice.Reading? {
        set(.starting, "Reading the output of `\(failure.command)`")
        let testDatabase = launchEnvironment != nil && databaseState?.status == .test
        let prompt = StudioStartAdvice.prompt(failure, appFolder: relativeAppFolder, testDatabase: testDatabase, attempts: attempts)
        var request = CLICompletion.Request(project: root, prompt: redactor.redact(text: prompt), systemPrompt: StudioStartAdvice.system,
                                            jsonSchema: StudioStartAdvice.schema, readableFolder: root)
        request.label = "ui-studio:start"
        request.timeout = 300
        request.effort = "medium"
        let operation = AIOperation<CLICompletion.Request, StudioStartAdvice.Reading?>(
            name: "ui-studio:start",
            parse: { StudioStartAdvice.reading(from: $0.structured) },
            onResult: { [weak self] result in self?.recordUsage(result.inputTokens, result.outputTokens, result.costUSD ?? 0) })
        do {
            let reading = try await operation.execute(request).output
            if reading == nil { sessionLog.add(.notice, problem: true, "The reading of the server's output came back in a form MarkView cannot read.") }
            return reading
        } catch is CancellationError {
            return nil
        } catch {
            sessionLog.add(.notice, problem: true, "The server's output could not be read by the assistant: \(error.localizedDescription)")
            return nil
        }
    }

    private enum StepEnd {
        case done
        case failed(StudioStartAdvice.Failure)
        /// The reason is shown, or the session closed.
        case shown
    }

    /// Runs the commands of a step in the application's folder, each to its end, in the environment of the server.
    private func run(_ step: StudioStartAdvice.Attempt, reason: String, target: WebAppTarget) async -> StepEnd {
        let environment: [String: String]
        if let launchEnvironment { environment = launchEnvironment } else { environment = await StudioLaunchEnvironment.make().environment }
        for command in step.commands {
            set(.starting, "Running `\(command)`: the output of the server asks for it")
            switch await runToItsEnd(command, in: target.folder, environment: environment) {
            case .dropped:
                return .shown
            case .notStarted(let why):
                set(.failed, "`\(command)`, which the server's output asks for, could not be run: \(why)")
                return .shown
            case .timedOut:
                set(.failed, "`\(command)`, which the server's output asks for, did not end within ten minutes. See its output below.")
                return .shown
            case .ended(let code, let output):
                guard code == 0 else { return .failed(StudioStartAdvice.Failure(command: command, ending: .stopped(code), output: output)) }
                sessionLog.add(.notice, "`\(command)` is done.")
            }
        }
        return .done
    }

    /// Shows the failure with what is known about it.
    private func giveUp(_ failure: StudioStartAdvice.Failure, _ detail: String) -> WebAppTarget? {
        set(.failed, failure.message + " " + detail)
        return nil
    }

    private static func named(_ step: StudioStartAdvice.Attempt) -> String {
        let commands = step.commands.map { "`\($0)`" }.joined(separator: ", then ")
        let start = step.start.map { "starting with `\($0)`" }
        return [commands.isEmpty ? nil : commands, start].compactMap { $0 }.joined(separator: " and ")
    }
}
