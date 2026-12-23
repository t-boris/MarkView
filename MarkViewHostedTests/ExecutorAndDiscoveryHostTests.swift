import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


extension EditorHostTests {
    func testDeploymentExecutorLocalProcessesAndSSHValidation() async throws {
        await checkLocalExecutor()
        await checkSSHCommandLine()
        await checkConnectionProblems()
        try checkNodeSearchPath()
    }

    func testFeatureDiscoveryAndRecordedSettlements() throws {
        checkDiscoveryProgress()
        checkDiscoveryEstimates()
        checkOlderAndQuickFeatures()
        checkSectionReplacement()
        checkPendingSettlements()
        checkReferencedNumbersAndEdits()
        try checkPlanIssues()
    }
}

private func discoveryFeature(front: String, questions: [(id: String, status: String, priority: String)]) -> Feature {
    let (fm, body) = FrontMatter.split("---\n\(front)\n---\n\n# T\n")
    var feature = Feature(slug: "t", folder: URL(fileURLWithPath: "/tmp/t"), front: fm, overviewBody: body)
    feature.objects[.question] = questions.map { q in
        let (qf, qb) = FrontMatter.split("---\ntype: question\nid: \(q.id)\nstatus: \(q.status)\npriority: \(q.priority)\n---\n\n## Question\n\nQ\n")
        return FeatureObject(kind: .question, id: q.id, url: URL(fileURLWithPath: "/tmp/t/questions/\(q.id).md"), front: qf, body: qb)
    }
    return feature
}

private func featureObject(_ kind: FeatureObjectKind, _ id: String, _ front: String, _ body: String = "") -> FeatureObject {
    let (fm, b) = FrontMatter.split("---\ntype: \(kind.rawValue)\nid: \(id)\n\(front)\n---\n\n\(body)")
    return FeatureObject(kind: kind, id: id, url: URL(fileURLWithPath: "/tmp/t/\(id).md"), front: fm, body: b)
}

private let requirementFixtureBody = "## Statement\n\nOld rule.\n\n## Acceptance Criteria\n\n- [x] Kept\n- [ ] Old\n\n## Notes\n\nKeep me.\n"

private extension EditorHostTests {
    func checkLocalExecutor() async {
        let local = LocalExecutor(directory: nil)
        let hello = await local.run("echo hello; echo oops 1>&2", stdin: nil, timeout: 10)
        expectTrue(hello.succeeded && hello.stdout == "hello\n" && hello.stderr == "oops\n", "stdout and stderr are kept apart")
        let failing = await local.run("exit 3", stdin: nil, timeout: 10)
        expectTrue(failing.status == 3 && !failing.succeeded, "the exit status is kept")
        let cat = await local.run("cat", stdin: "from stdin\n", timeout: 10)
        expectTrue(cat.stdout == "from stdin\n", "stdin reaches the command")
        let started = Date()
        let slow = await local.run("sleep 20", stdin: nil, timeout: 1)
        expectTrue(slow.timedOut && Date().timeIntervalSince(started) < 8, "a slow command is stopped at the timeout (\(Date().timeIntervalSince(started)) s)")
        let big = await local.run("head -c 3000000 /dev/zero | tr '\\0' 'a'", stdin: nil, timeout: 20)
        expectTrue(big.truncated && big.stdout.utf8.count == CommandResult.outputCap, "output is cut at the cap")
        let both = await local.run("yes x | head -n 300000 1>&2; echo done", stdin: nil, timeout: 20)
        expectTrue(both.stdout == "done\n", "a noisy stderr cannot stall the command")
        let path = await local.run("command -v ls", stdin: nil, timeout: 10)
        expectTrue(path.succeeded, "the PATH of a shell is set")
    }

    /// The ssh command line.
    func checkSSHCommandLine() async {
        var env = DeploymentEnvironment(id: "prod", name: "Prod", kind: .ssh, host: "web-1.example.com", user: "deploy", port: 2222)
        let args = SSHExecutor.arguments(for: env) ?? []
        expectTrue(args.contains("BatchMode=yes") && args.contains("2222") && args.last == "deploy@web-1.example.com", "ssh: batch mode, port, destination last: \(args)")
        expectTrue(!args.contains("-i"), "ssh: no key option without a key file")
        env.identityFile = "~/.ssh/prod"
        let withKey = SSHExecutor.arguments(for: env) ?? []
        expectTrue(withKey.contains("-i") && withKey.contains(NSHomeDirectory() + "/.ssh/prod") && withKey.contains("IdentitiesOnly=yes"), "ssh: the key file is expanded and the only one used")
        env.host = "-oProxyCommand=touch /tmp/pwned"
        expectTrue(SSHExecutor.arguments(for: env) == nil, "ssh: a host that looks like an option is refused")
        let refused = await SSHExecutor(environment: env).run("uptime", stdin: nil, timeout: 5)
        expectTrue(refused.status == 255 && refused.stderr.contains("not valid"), "and nothing runs")
    }

    /// What ssh said.
    func checkConnectionProblems() async {
        func result(_ text: String, status: Int32 = 255) -> CommandResult { CommandResult(status: status, stdout: "", stderr: text) }
        expectTrue(ConnectionProblem.from(result("Host key verification failed.")) == .hostKeyUnknown, "unknown host key")
        expectTrue(ConnectionProblem.from(result("@@@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @@@")) == .hostKeyChanged, "changed host key")
        expectTrue(ConnectionProblem.from(result("deploy@h: Permission denied (publickey).")) == .authFailed, "refused key")
        if case .unreachable(let line)? = ConnectionProblem.from(result("ssh: connect to host h port 22: Connection refused")) { expectTrue(line.contains("refused"), "refused connection") } else { expectTrue(false, "refused connection") }
        expectTrue(ConnectionProblem.from(CommandResult(status: -1, stdout: "", stderr: "", timedOut: true)) == .timedOut, "timeout")
        expectTrue(ConnectionProblem.from(CommandResult(status: 1, stdout: "", stderr: "grep: no match")) == nil, "a failing remote command is not a connection problem")
        expectTrue(ConnectionProblem.from(CommandResult(status: 0, stdout: "x", stderr: "")) == nil, "success is not a problem")
        expectTrue(ConnectionProblem.hostKeyChanged.message.contains("will not continue"), "a changed key is never trusted")
        expectTrue(await HostKeys.scan(host: "-oProxyCommand=x", port: 22) == nil, "host key scan refuses an unsafe host")
    }

    /// The person's own Node comes first on the PATH (nvm default alias).
    func checkNodeSearchPath() throws {
        let fakeHome = NSTemporaryDirectory() + "mv-home-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: fakeHome) }
        for version in ["v20.20.2", "v22.22.3", "v22.9.0", "v24.21.0"] {
            try FileManager.default.createDirectory(atPath: fakeHome + "/.nvm/versions/node/\(version)/bin", withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(atPath: fakeHome + "/.nvm/alias", withIntermediateDirectories: true)
        func nvmDefault(_ text: String) throws { try text.write(toFile: fakeHome + "/.nvm/alias/default", atomically: true, encoding: .utf8) }
        try nvmDefault("22\n")
        expectTrue(LocalExecutor.nodeBinDirectories(home: fakeHome) == [fakeHome + "/.nvm/versions/node/v22.22.3/bin"], "nvm default 22 is the newest installed 22.x (not 22.9.0)")
        try nvmDefault("v20.20.2")
        expectTrue(LocalExecutor.nodeBinDirectories(home: fakeHome) == [fakeHome + "/.nvm/versions/node/v20.20.2/bin"], "an exact nvm default")
        try nvmDefault("lts/*")
        expectTrue(LocalExecutor.nodeBinDirectories(home: fakeHome) == [fakeHome + "/.nvm/versions/node/v24.21.0/bin"], "a named alias falls back to the newest installed")
        try nvmDefault("26")
        expectTrue(LocalExecutor.nodeBinDirectories(home: fakeHome).isEmpty, "a version that is not installed adds nothing")
        try nvmDefault("22")
        let searchPath = LocalExecutor.searchPath(home: fakeHome).split(separator: ":").map(String.init)
        expectTrue(searchPath.first == fakeHome + "/.nvm/versions/node/v22.22.3/bin" && searchPath.firstIndex(of: "/opt/homebrew/bin")! > 0, "the nvm Node precedes Homebrew's")
        expectTrue(LocalExecutor.nodeBinDirectories(home: fakeHome + "/nowhere").isEmpty, "no nvm, no change")
    }

    func checkDiscoveryProgress() {
        // A fresh feature: nothing asked, no estimate — discovery has not run.
        let fresh = discoveryFeature(front: "title: T\nstatus: exploring", questions: [])
        expectTrue(!fresh.isUnderstood, "fresh feature is not understood")
        expectTrue(fresh.openQuestions.isEmpty, "fresh feature has no open question")

        // The intake asked three questions: not understood while any is open.
        let asked = discoveryFeature(front: "title: T\nstatus: exploring\nquestions_left: \"3\"",
                            questions: [("Q-001", "open", "normal"), ("Q-002", "open", "blocking"), ("Q-003", "answered", "normal")])
        expectTrue(!asked.isUnderstood, "open questions keep discovery running")
        expectTrue(asked.openQuestions.map(\.id) == ["Q-002", "Q-001"], "blocking questions come first")
        expectTrue(!asked.discoveryDone, "discovery is not done while a question is open")
    }

    func checkDiscoveryEstimates() {
        // Every question settled, the AI expects none: done — whatever the dimensions say.
        let done = discoveryFeature(front: "title: T\nstatus: exploring\nquestions_left: \"0\"\nunderstanding:\n  Problem: known\n  Security: unknown",
                           questions: [("Q-001", "answered", "normal"), ("Q-002", "deferred", "blocking")])
        expectTrue(done.isUnderstood, "settled questions and questions_left 0 end discovery")
        expectTrue(done.discoveryDone, "discoveryDone follows")
        expectTrue(done.readinessConditions.first { $0.name == "Feature understood" }.map { $0.met } == true, "readiness: feature understood met")

        // Every question settled but the AI expects more: not done.
        let more = discoveryFeature(front: "title: T\nstatus: exploring\nquestions_left: \"2\"",
                           questions: [("Q-001", "answered", "normal")])
        expectTrue(!more.isUnderstood, "questions_left above 0 keeps discovery open")
        expectTrue(more.discoveryDone, "but the round is over (nothing open) so leaving Explore approves")
        expectTrue(more.readinessConditions.first { $0.name == "Feature understood" }.map { !$0.met } == true, "readiness: not met while the AI expects more")
    }

    func checkOlderAndQuickFeatures() {
        // A feature from before this rule: every dimension known or n/a, no estimate.
        var legacyFront = "title: T\nstatus: review\nunderstanding:\n"
        for dimension in FeatureVocabulary.understanding { legacyFront += "  \(dimension): \(dimension == "Security" ? "n/a" : "known")\n" }
        let legacy = discoveryFeature(front: legacyFront, questions: [("Q-001", "answered", "normal")])
        expectTrue(legacy.isUnderstood, "legacy feature with every dimension known counts as understood")

        // Quick feature: no questions, questions_left 0.
        let quick = discoveryFeature(front: "title: T\nstatus: ready\nintake: quick\nquestions_left: \"0\"", questions: [])
        expectTrue(quick.isUnderstood, "quick feature is understood at once")
    }

    /// BUG-023: review convergence — decisions written into requirements, settled findings remembered.
    func checkSectionReplacement() {
        let requirementBody = requirementFixtureBody
        let rewritten = FeatureObject.replacingSection("Statement", in: requirementBody, with: "New rule.")
        expectTrue(rewritten.contains("## Statement\n\nNew rule.\n\n## Acceptance Criteria"), "a section's text is replaced in place")
        expectTrue(!rewritten.contains("Old rule."), "the old section text is gone")
        expectTrue(rewritten.contains("## Notes\n\nKeep me."), "other sections stay")
        let lastReplaced = FeatureObject.replacingSection("Notes", in: requirementBody, with: "Changed.")
        expectTrue(lastReplaced.hasSuffix("## Notes\n\nChanged.\n") && lastReplaced.contains("- [ ] Old"), "the last section is replaced up to the end")
        let appended = FeatureObject.replacingSection("Statement", in: "## Acceptance Criteria\n\n- [ ] A\n", with: "S.")
        expectTrue(appended.hasSuffix("## Statement\n\nS.\n") && appended.hasPrefix("## Acceptance Criteria"), "a missing section is appended")
        expectTrue(FeatureObject.acceptanceCriteria(in: requirementBody).map(\.done) == [true, false], "criteria are read from a body")
        let writtenBody = FeatureObject.requirementBody(statement: "The system shall list tickets.", criteria: ["Shows 20 per page", "Sorted by SLA"])
        expectTrue(writtenBody == "## Statement\n\nThe system shall list tickets.\n\n## Acceptance Criteria\n\n- [ ] Shows 20 per page\n- [ ] Sorted by SLA\n", "a requirement body is the statement and its open criteria")
        expectTrue(FeatureObject.acceptanceCriteria(in: writtenBody).map(\.text) == ["Shows 20 per page", "Sorted by SLA"]
              && FeatureObject.acceptanceCriteria(in: writtenBody).allSatisfy { !$0.done }, "the criteria of a written requirement are read back, none of them done")
    }

    func checkPendingSettlements() {
        var decided = discoveryFeature(front: "title: T\nstatus: review", questions: [])
        decided.objects[.decision] = [featureObject(.decision, "DEC-001", "status: proposed"),
                                      featureObject(.decision, "DEC-002", "status: accepted\napplied: 2026-10-04"),
                                      featureObject(.decision, "DEC-003", "status: rejected"),
                                      featureObject(.decision, "DEC-004", "status: accepted")]
        decided.objects[.finding] = [featureObject(.finding, "F-001", "status: resolved", "## Resolution\n\nAI: write X into REQ-001.\n"),
                                     featureObject(.finding, "F-002", "status: resolved\nresolved_by: DEC-004", "## Resolution\n\nSee DEC-004.\n"),
                                     featureObject(.finding, "F-003", "status: resolved\napplied: 2026-10-04", "## Resolution\n\nDone.\n"),
                                     featureObject(.finding, "F-004", "status: dismissed", "## Resolution\n\nNo.\n")]
        expectTrue(decided.settlementsToApply.map(\.id) == ["DEC-001", "DEC-004", "F-001"],
              "pending: decisions in force and text-only resolutions not yet applied")

        let resolved = featureObject(.finding, "F-001", "status: resolved", "## Finding\n\nX\n\n## Resolution\n\nAI: do Y — see DEC-001.\n")
        expectTrue(resolved.settlement == "AI: do Y — see DEC-001.", "a resolved finding carries its resolution")
        expectTrue(featureObject(.finding, "F-002", "status: dismissed\ndismissed_reason: gone").settlement == "dismissed: gone", "a dismissed finding carries its reason")
        expectTrue(featureObject(.finding, "F-003", "status: open").settlement.isEmpty, "an open finding is not settled")
    }

    /// BUG-024: a number still referenced is never reused; overview edits touch only exact unique passages.
    func checkReferencedNumbersAndEdits() {
        var referenced = discoveryFeature(front: "title: T\nstatus: review", questions: [])
        referenced.overviewBody = "Decision groups: see DEC-009.\n"
        referenced.objects[.decision] = [featureObject(.decision, "DEC-001", "status: accepted")]
        referenced.objects[.requirement] = [featureObject(.requirement, "REQ-001", "status: approved\ndecisions: [DEC-001, DEC-012]", "## Statement\n\nPer DEC-007.\n")]
        expectTrue(referenced.nextID(.decision) == "DEC-013", "a deleted decision still linked (DEC-012) is not reused")
        expectTrue(Set(referenced.referencedNumbers(.decision)) == Set([1, 7, 9, 12]), "references in links, texts and the overview count")
        expectTrue(referenced.nextID(.finding) == "F-001", "a kind without references starts at 1")

        let overview = "# R01\n\nThe six decision groups remain open.\n\nKeep me. Keep me.\n"
        let edited = FeatureObject.applyingEdits([(find: "The six decision groups remain open.", replace: "All six groups are decided."),
                                                  (find: "Keep me.", replace: "Gone."),
                                                  (find: "Not there", replace: "X"),
                                                  (find: "", replace: "Y")], to: overview)
        expectTrue(edited.applied == 1 && edited.text.contains("All six groups are decided.") && edited.text.contains("Keep me. Keep me."),
              "only an exact, unique passage is edited")
    }

    /// The issues and the epic created from the plan belong to the feature (Build → Approve & create GitHub issues).
    func checkPlanIssues() throws {
        let planRoot = FileManager.default.temporaryDirectory.appendingPathComponent("plan-issues-\(UUID().uuidString)/with-plan")
        try FileManager.default.createDirectory(at: planRoot.appendingPathComponent("implementation"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: planRoot.deletingLastPathComponent()) }
        try "---\ntitle: T\nstatus: review\nissues: [\"#3\"]\n---\n\nBody.\n".write(to: planRoot.appendingPathComponent("overview.md"), atomically: true, encoding: .utf8)
        var plan = FrontMatter()
        plan.set("type", "plan")
        plan.set("epic", "9")
        plan["issues"] = .list([PlannedIssue(id: "I-1", title: "A", summary: "s", requirements: ["REQ-001"], decisions: [], github: 7).yaml,
                                PlannedIssue(id: "I-2", title: "B", summary: "s", requirements: ["REQ-002"], decisions: []).yaml])
        try plan.join(body: "# Plan\n\n## I-1: A (#7)\n").write(to: planRoot.appendingPathComponent("implementation/plan.md"), atomically: true, encoding: .utf8)
        let planned = Feature.load(folder: planRoot)
        expectTrue(planned?.issueNumbers == [3, 7, 9], "plan issues and the epic count as the feature's issues, with the overview's own: \(String(describing: planned?.issueNumbers))")
    }
}
