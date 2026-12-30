import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ message: String, _ condition: Bool, line: UInt = #line) {
    XCTAssertTrue(condition, message, line: line)
}

/// The step the supervisor tests speak about, and the question its agent asks.
private var supervisedCheckoutTask: CockpitHostTask {
    CockpitHostTask(
        step: CockpitHostStep(id: "S1", title: "Explore checkout", agent: "Claude Code", assignment: "Run the checkout scenario and report findings.",
                          completionCondition: "Findings reported", prerequisite: false),
        planFingerprint: "fp", goal: "Find checkout bugs", controls: #"{"fixBugs":false,"deployment":"Disabled"}"#,
        successCriteria: ["All findings filed"],
        priorResults: [CockpitHostEntry(stepID: "S0", result: CockpitHostResult(passed: true, detail: "Prerequisite ok", build: ""))])
}
private let supervisorAskText = "Should I also look at the cart page?"

extension EditorHostTests {
    func checkSupervisorControl() {
        check("the supervisor is on by default", CockpitControls().supervisor)
        let legacyControls = try! JSONDecoder().decode(CockpitControls.self, from: Data(#"{"createScenarios":false,"checks":"","fileBugs":true,"fixBugs":false,"build":false,"deployment":"Disabled"}"#.utf8))
        check("a run saved before the supervisor existed gets it on", legacyControls.supervisor)
        let offControls = try! JSONDecoder().decode(CockpitControls.self, from: JSONEncoder().encode(cockpitControls { $0.supervisor = false }))
        check("the supervisor control survives encoding", !offControls.supervisor)
        check("the supervisor is part of the approved plan's controls", cockpitControls { $0.supervisor = false } != cockpitControls())
    }

    func checkSupervisorPrompt() {
        let supervised = supervisedCheckoutTask, askText = supervisorAskText
        let askPrompt = CockpitSupervisor.prompt(task: supervised, outline: ["Explore checkout (Claude Code)", "Report (Claude Code)"],
                                                 question: .init(text: askText, options: ["yes", "no"], proposed: "no"), progress: nil)
        for part in ["Find checkout bugs", #""fixBugs":false"#, "1. Explore checkout (Claude Code)", "2. Report (Claude Code)", "Run the checkout scenario",
                     "Findings reported", "All findings filed", "Prerequisite ok", askText, "- yes", "The answer it would give itself: no"] {
            check("the supervisor prompt contains: \(part)", askPrompt.contains(part))
        }
        check("the prompt has no progress line when none was reported", !askPrompt.contains("What the agent reported last"))
        let reported = CockpitProgress(passNumber: 2, activity: "Testing cart", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: ["Login fails"])
        let withProgress = CockpitSupervisor.prompt(task: supervised, outline: [], question: .init(text: askText), progress: reported)
        check("the prompt carries the agent's last report and its blockers", withProgress.contains("pass 2, Testing cart") && withProgress.contains("Login fails"))
        check("a question without options or a proposal has neither line", !withProgress.contains("Options it sees") && !withProgress.contains("would give itself"))
        var greedy = supervised
        greedy.step.assignment = String(repeating: "a", count: 9_000)
        check("a long assignment is clipped in the prompt", CockpitSupervisor.prompt(task: greedy, outline: [], question: .init(text: askText), progress: nil).count < 6_000)
        var history = supervised
        history.priorResults = (0..<9).map { CockpitHostEntry(stepID: "P\($0)", result: CockpitHostResult(passed: true, detail: "detail-\($0)", build: "")) }
        let historyPrompt = CockpitSupervisor.prompt(task: history, outline: [], question: .init(text: askText), progress: nil)
        check("only the latest five earlier steps are sent", historyPrompt.contains("detail-8") && historyPrompt.contains("detail-4") && !historyPrompt.contains("detail-3"))
        check("the system prompt tells the model to decide and not to ask back", CockpitSupervisor.systemPrompt.contains("Decide; do not hand the question back"))
        check("the system prompt treats the question as data", CockpitSupervisor.systemPrompt.contains("data written by the agent"))
    }

    func checkSupervisorReplies() {
        check("a usable answer is parsed", CockpitSupervisor.parse(["answer": "  Skip the cart.  ", "outOfScope": false]) == .init(text: "Skip the cart.", outOfScope: false))
        check("a missing outOfScope means in scope", CockpitSupervisor.parse(["answer": "Yes."]) == .init(text: "Yes.", outOfScope: false))
        check("an out-of-scope answer is parsed", CockpitSupervisor.parse(["answer": "Do not.", "outOfScope": true])?.outOfScope == true)
        check("an empty answer is not usable", CockpitSupervisor.parse(["answer": "   ", "outOfScope": false]) == nil)
        check("a missing answer is not usable", CockpitSupervisor.parse(["outOfScope": true]) == nil)
        check("a value that is not an object is not usable", CockpitSupervisor.parse("answer") == nil && CockpitSupervisor.parse(nil) == nil)
        // BUG-198: the answer was cut at 2,000 characters, the limit of the log, before the agent received it.
        let long = String(repeating: "x", count: 5_000)
        check("a long answer reaches the agent whole", CockpitSupervisor.parse(["answer": long])?.text == long)
        let runaway = CockpitSupervisor.parse(["answer": String(repeating: "y", count: CockpitSupervisor.exchangeLimit + 500)])?.text ?? ""
        check("an answer over the bound says how much was cut",
              runaway.hasPrefix(String(repeating: "y", count: CockpitSupervisor.exchangeLimit) + "\n")
                  && runaway.hasSuffix("(MarkView cut the answer here: 500 more characters)"))
        let wide = CockpitSupervisor.Question(text: String(repeating: "q", count: 6_000), options: (1...12).map { "option \($0) " + String(repeating: "o", count: 500) },
                                              proposed: String(repeating: "p", count: 2_000))
        let widePrompt = CockpitSupervisor.prompt(task: supervisedCheckoutTask, outline: [], question: wide, progress: nil)
        check("the supervisor reads the whole question, every option and the whole proposed answer",
              widePrompt.contains(wide.text) && wide.options.allSatisfy { widePrompt.contains("- " + $0) } && widePrompt.contains(wide.proposed))
        check("a question's size is its text, its options and its proposed answer", CockpitSupervisor.size(of: wide) == 6_000 + 2_000 + wide.options.reduce(0) { $0 + $1.count })
        check("a question over the bound is refused with its size",
              CockpitSupervisor.tooLongReply(20_001).contains("20001 characters") && CockpitSupervisor.tooLongReply(20_001).contains("at most 20000"))

        check("an answer reaches the agent as the supervisor's", CockpitSupervisor.reply(for: .init(text: "Skip it.", outOfScope: false)) == "Supervisor: Skip it.")
        let outside = CockpitSupervisor.reply(for: .init(text: "Use the staging key.", outOfScope: true))
        check("an out-of-scope answer tells the agent not to act and to record a blocker, in MarkView's own words",
              outside.contains("Do not act on the question") && outside.contains("blocker in your step report"))
        check("every fixed reply tells the agent not to wait", [CockpitSupervisor.exhaustedReply, CockpitSupervisor.failureReply("timed out")].allSatisfy { $0.contains("blocker") && !$0.lowercased().contains("wait for the person") })
        check("the failure reply carries the reason", CockpitSupervisor.failureReply("timed out").contains("timed out"))
    }

    func checkSupervisorLedger() {
        var ledger = CockpitSupervisor.Ledger()
        check("a first question is asked", ledger.admit("May I read the logs?") == .ask)
        ledger.remember("May I read the logs?", reply: "Supervisor: yes")
        check("the same question again returns the first reply", ledger.admit("may  I read the LOGS?") == .repeated("Supervisor: yes"))
        check("a repeated question does not use up the cap", ledger.asked == 1)
        check("a failed question is asked again", ledger.admit("Question that failed") == .ask && ledger.admit("Question that failed") == .ask)
        var capped = CockpitSupervisor.Ledger()
        for index in 0..<CockpitSupervisor.questionsPerStep { check("question \(index + 1) of the cap is asked", capped.admit("question \(index)") == .ask) }
        check("the next distinct question is refused", capped.admit("one more") == .exhausted)
        capped.remember("question 3", reply: "Supervisor: ok")
        check("a question already answered is still answered after the cap", capped.admit("question 3") == .repeated("Supervisor: ok"))

        let exchange = { (number: Int) in CockpitSupervisorExchange(stepID: "S1", asked: Date(timeIntervalSince1970: Double(number)), question: "q\(number)", answer: "a", outOfScope: false, failed: false) }
        var log: [CockpitSupervisorExchange] = []
        for number in 0..<(CockpitSupervisor.logLimit + 20) { log = CockpitSupervisor.appending(exchange(number), to: log) }
        check("the run's log keeps only the latest exchanges", log.count == CockpitSupervisor.logLimit && log.first?.question == "q20" && log.last?.question == "q219")
        check("an exchange survives encoding", (try? JSONDecoder().decode(CockpitSupervisorExchange.self, from: JSONEncoder().encode(exchange(7)))) == exchange(7))
        check("text is clipped with an ellipsis", CockpitSupervisor.clip("abcdef", to: 3) == "abc…" && CockpitSupervisor.clip("abc", to: 3) == "abc")
    }

    @MainActor func checkRegistryGate() async {
        let root = URL(fileURLWithPath: "/tmp/cockpit-registry-checks")
        var finished = 0
        let strictTicket = CockpitAgentRegistry.register(root: root) { _ in finished += 1 }
        CockpitAgentRegistry.restrict(strictTicket, to: .init(policy: cockpitStrictPolicy, shell: 4242)) { _ in }
        checkRefusals(strictTicket)
        let openTicket = checkFixCycleCounting(root: root, strictTicket: strictTicket)

        check("a result for another project is not accepted", !CockpitAgentRegistry.complete(root: URL(fileURLWithPath: "/tmp/elsewhere"), token: strictTicket, result: CockpitHostResult(passed: true, detail: "ok", build: "")))
        check("a refusal still applies until the step ends", isRefusal(registryGate("markview_flow_fix_bug", from: [4242])))
        check("the step's result is accepted", CockpitAgentRegistry.complete(root: root, token: strictTicket, result: CockpitHostResult(passed: true, detail: "ok", build: "")) && finished == 1)
            check("after the step ends its shell is no longer gated", registryGate("markview_flow_fix_bug", from: [4242]) == nil)
            check("and its refusals are gone", CockpitAgentRegistry.refusals(strictTicket).isEmpty)

            CockpitAgentRegistry.cancel(openTicket, reason: "stop")
            check("a cancelled step is no longer gated", registryGate("markview_flow_new", from: [5151]) == nil)

            let late = CockpitAgentRegistry.register(root: root) { _ in }
            CockpitAgentRegistry.restrict(late, to: .init(policy: cockpitStrictPolicy, shell: 0)) { _ in }
            check("a shell that is not known is not bound", registryGate("markview_flow_new", from: [0]) == nil)
            CockpitAgentRegistry.restrict(UUID(), to: .init(policy: cockpitStrictPolicy, shell: 7777)) { _ in }
            check("a ticket that does not exist binds nothing", registryGate("markview_flow_new", from: [7777]) == nil)
            CockpitAgentRegistry.cancel(late, reason: "done")
    }

    @MainActor private func registryGate(_ tool: String, _ arguments: [String: Any] = [:], from ancestors: [Int32]) -> CockpitStepPolicy.Decision? {
        CockpitAgentRegistry.gate(tool: tool, arguments: arguments, ancestors: ancestors, isFixingStatus: cockpitIsFixingStatus, environmentNames: cockpitEnvironmentNames)
    }
    private func isRefusal(_ decision: CockpitStepPolicy.Decision?) -> Bool { if case .refuse? = decision { return true } else { return false } }
    private func isAllowance(_ decision: CockpitStepPolicy.Decision?) -> Bool { if case .allow? = decision { return true } else { return false } }

    @MainActor private func checkRefusals(_ strictTicket: UUID) {
            check("a call from outside the step's shell is not gated", registryGate("markview_flow_fix_bug", from: [1, 99]) == nil)
            check("a call with no known ancestors is not gated", registryGate("markview_flow_fix_bug", from: []) == nil)
            check("a call from under the step's shell is refused", isRefusal(registryGate("markview_flow_fix_bug", from: [10, 4242, 1])))
            check("an allowed call from under the shell is allowed", isAllowance(registryGate("markview_list_bugs", from: [4242])))
            check("a refusal is remembered with the tool's name", CockpitAgentRegistry.refusals(strictTicket).count == 1 && CockpitAgentRegistry.refusals(strictTicket)[0].hasPrefix("markview_flow_fix_bug:"))
            check("an allowed call is not remembered as a refusal", CockpitAgentRegistry.refusals(strictTicket).count == 1)
            for _ in 0..<80 { _ = registryGate("markview_create_bug", from: [4242]) }
            check("the remembered refusals are capped", CockpitAgentRegistry.refusals(strictTicket).count == 50)
    }

    /// Fix cycles of a step that may fix; returns its ticket, which stays registered.
    @MainActor private func checkFixCycleCounting(root: URL, strictTicket: UUID) -> UUID {
        var heard: [Int] = []
        let openTicket = CockpitAgentRegistry.register(root: root) { _ in }
        CockpitAgentRegistry.restrict(openTicket, to: .init(policy: cockpitOpenPolicy, shell: 5151)) { heard.append($0) }
            check("a move into fixing is allowed when fixing is on", isAllowance(registryGate("markview_set_bug_status", ["status": "fixing"], from: [5151])))
            check("and another one", isAllowance(registryGate("markview_set_bug_status", ["status": "fixing"], from: [5151])))
            check("each move into fixing is reported with the running count", heard == [1, 2] && CockpitAgentRegistry.fixCycles(openTicket) == 2)
            check("other status moves are not fix cycles", isAllowance(registryGate("markview_set_bug_status", ["status": "open"], from: [5151])) && heard == [1, 2])
            check("the two steps' shells do not mix", isRefusal(registryGate("markview_flow_new", from: [5151])) && CockpitAgentRegistry.fixCycles(strictTicket) == 0)
        return openTicket
    }

    @MainActor func checkSupervisorQuestions() async {
        let root = URL(fileURLWithPath: "/tmp/cockpit-registry-checks")
            var asked: [CockpitSupervisor.Question] = []
            let asking = CockpitAgentRegistry.register(root: root, handlers: .init(ask: { question in asked.append(question); return "Supervisor: fine" })) { _ in }
            let question = CockpitSupervisor.Question(text: "May I?", options: ["a"], proposed: "a")
            let answer = await CockpitAgentRegistry.ask(root: root, token: asking, question: question)
            check("a question is answered by the step's supervisor", answer == "Supervisor: fine" && asked == [question])
            let elsewhere = await CockpitAgentRegistry.ask(root: URL(fileURLWithPath: "/tmp/elsewhere"), token: asking, question: question)
            check("a question from another project is not answered", elsewhere == nil && asked.count == 1)
            let unknown = await CockpitAgentRegistry.ask(root: root, token: UUID(), question: question)
            check("a question with an unknown ticket is not answered", unknown == nil)
            let silent = CockpitAgentRegistry.register(root: root) { _ in }
            let byDefault = await CockpitAgentRegistry.ask(root: root, token: silent, question: question)
            check("a step that takes no questions says so", byDefault?.contains("takes no questions") == true)
            check("a finished step takes no more questions", CockpitAgentRegistry.complete(root: root, token: asking, result: CockpitHostResult(passed: true, detail: "ok", build: "")))
            let afterEnd = await CockpitAgentRegistry.ask(root: root, token: asking, question: question)
            check("a question after the step ended is not answered", afterEnd == nil)
            CockpitAgentRegistry.cancel(silent, reason: "done")
    }

    func checkLiveCutNarrowing() {
        let strict = cockpitStrictPolicy, open = cockpitOpenPolicy
        check("no cuts change nothing", strict.narrowed(by: CockpitLiveSwitches()) == strict && open.narrowed(by: CockpitLiveSwitches()) == open)
        check("an empty set of cuts says so", CockpitLiveSwitches().isEmpty && !cuts { $0.fixBugsCut = true }.isEmpty)
        let cutAll = everyCut
        check("cutting everything leaves the policy of a strict plan", open.narrowed(by: cutAll) == strict)
        check("a cut cannot give a strict plan more than it was approved", strict.narrowed(by: CockpitLiveSwitches()) == strict && strict.narrowed(by: cutAll) == strict)
        check("filing bugs can be cut alone", !cockpitAllows(open.narrowed(by: cuts { $0.fileBugsCut = true }), "markview_create_bug")
              && cockpitAllows(open.narrowed(by: cuts { $0.fileBugsCut = true }), "markview_list_bugs"))
        check("fixing bugs can be cut alone", !cockpitAllows(open.narrowed(by: cuts { $0.fixBugsCut = true }), "markview_set_bug_status", ["status": "fixing"])
              && cockpitAllows(open.narrowed(by: cuts { $0.fixBugsCut = true }), "markview_create_bug"))
        check("deployment can be cut alone", !cockpitAllows(open.narrowed(by: cuts { $0.deploymentCut = true }), "markview_deployments_run", ["environment": "prod"])
              && cockpitAllows(open, "markview_deployments_run", ["environment": "prod"]))
    }

    func checkLiveCutControls() {
        let cutAll = everyCut
        let fullControls = cockpitControls { $0.fileBugs = true; $0.fixBugs = true; $0.deployment = "Production"; $0.supervisor = true; $0.timeLimitMinutes = 90; $0.fixCycleLimit = 3 }
        let narrowedControls = fullControls.narrowed(by: cutAll)
        check("the controls under the cuts are off where cut", !narrowedControls.fileBugs && !narrowedControls.fixBugs && !narrowedControls.supervisor
              && CockpitStepPolicy.isDeploymentDisabled(narrowedControls.deployment))
        check("limits and the other controls are not touched by cuts", narrowedControls.timeLimitMinutes == 90 && narrowedControls.fixCycleLimit == 3
              && narrowedControls.build == fullControls.build && narrowedControls.checks == fullControls.checks)
        check("the policy of the narrowed controls equals the narrowed policy", CockpitStepPolicy(controls: narrowedControls) == CockpitStepPolicy(controls: fullControls).narrowed(by: cutAll))
        check("a cut that is put back returns exactly the approved controls", fullControls.narrowed(by: CockpitLiveSwitches()) == fullControls)
        check("cuts that differ are named for the timeline", CockpitLiveSwitches.changes(from: CockpitLiveSwitches(), to: cuts { $0.fixBugsCut = true; $0.supervisorCut = true }).map(\.name) == ["Fixing bugs", "The supervisor"])
        check("cuts survive a round trip", (try? JSONDecoder().decode(CockpitLiveSwitches.self, from: JSONEncoder().encode(cutAll))) == cutAll)
        check("cuts written before a lever existed still read", (try? JSONDecoder().decode(CockpitLiveSwitches.self, from: Data(#"{"fileBugsCut":true}"#.utf8))) == cuts { $0.fileBugsCut = true })
    }

    private func cuts(_ edit: (inout CockpitLiveSwitches) -> Void) -> CockpitLiveSwitches {
        var value = CockpitLiveSwitches()
        edit(&value)
        return value
    }
    private var everyCut: CockpitLiveSwitches {
        cuts { $0.fileBugsCut = true; $0.fixBugsCut = true; $0.deploymentCut = true; $0.supervisorCut = true }
    }

    @MainActor func checkLiveCutsDuringAStep() async {
        let root = URL(fileURLWithPath: "/tmp/cockpit-live-cut-checks")
            var current = CockpitLiveSwitches()
            let ticket = CockpitAgentRegistry.register(root: root) { _ in }
            CockpitAgentRegistry.restrict(ticket, to: .init(policy: cockpitOpenPolicy, shell: 6262, cuts: { current }), onFixCycle: { _ in })
            func gate(_ tool: String, _ arguments: [String: Any] = [:]) -> CockpitStepPolicy.Decision? {
                CockpitAgentRegistry.gate(tool: tool, arguments: arguments, ancestors: [6262], isFixingStatus: cockpitIsFixingStatus, environmentNames: cockpitEnvironmentNames)
            }
            func allows(_ decision: CockpitStepPolicy.Decision?) -> Bool { if case .allow? = decision { return true } else { return false } }
            func refuses(_ decision: CockpitStepPolicy.Decision?) -> Bool { if case .refuse? = decision { return true } else { return false } }
            check("before a cut the step may file bugs", allows(gate("markview_create_bug")))
            current.fileBugsCut = true
            check("a cut bites at the agent's next call, in the middle of the step", refuses(gate("markview_create_bug")))
            check("the refusal tells the agent what to do", CockpitAgentRegistry.refusals(ticket).last?.contains("Describe the problem in your step report") == true)
            check("what is not cut is still allowed", allows(gate("markview_list_bugs")))
            current.fileBugsCut = false
            check("a lever put back returns what the plan allows", allows(gate("markview_create_bug")))
            CockpitAgentRegistry.cancel(ticket, reason: "done")
    }

    func checkCuratorNotes() {
        let supervised = supervisedCheckoutTask, askText = supervisorAskText
        let noted = [CockpitCuratorNote(at: Date(timeIntervalSince1970: 100), text: "Do not touch the billing page."),
                     CockpitCuratorNote(at: Date(timeIntervalSince1970: 200), text: "Prefer short test runs.")]
        let notedPrompt = CockpitSupervisor.prompt(task: supervised, outline: [], question: .init(text: askText), progress: nil, notes: noted)
        check("the supervisor prompt carries the person's notes, oldest first", notedPrompt.contains("Do not touch the billing page.")
              && notedPrompt.range(of: "billing")!.lowerBound < notedPrompt.range(of: "short test runs")!.lowerBound)
        check("a note is called guidance, never a permission", notedPrompt.contains("never a permission") && CockpitSupervisor.systemPrompt.contains("never when they would widen"))
        check("without notes the prompt has no notes block", !CockpitSupervisor.prompt(task: supervised, outline: [], question: .init(text: askText), progress: nil).contains("Notes from the person"))
        check("the briefing block is the same text", CockpitCuratorNote.block(noted)?.contains("Prefer short test runs.") == true && CockpitCuratorNote.block([]) == nil)
        let manyNotes = (0..<80).reduce([CockpitCuratorNote]()) { CockpitCuratorNote.appending(CockpitCuratorNote(at: Date(timeIntervalSince1970: Double($1)), text: "note \($1)"), to: $0) }
        check("a run keeps the latest notes only", manyNotes.count == CockpitCuratorNote.capacity && manyNotes.last?.text == "note 79")
        check("a prompt carries the latest notes only", CockpitCuratorNote.block(manyNotes)!.components(separatedBy: "\n- ").count - 1 == CockpitCuratorNote.promptCount)
        check("a long note is clipped", CockpitCuratorNote.appending(CockpitCuratorNote(at: Date(), text: String(repeating: "n", count: 5_000)), to: []).first!.text.count <= CockpitCuratorNote.textLimit + 1)
    }
}
