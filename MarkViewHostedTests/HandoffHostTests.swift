import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


extension EditorHostTests {
    func testDefinitionOfDoneStorageAndPrompt() throws {
        let standard = DefinitionOfDone.standard
        checkStandardGoalText(standard)
        let withCustom = checkedCustomGoalText(standard)

        // Storage in a throwaway folder.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dod-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        checkDefinitionRoundTrip(withCustom, root: root)
        checkOlderDefinitionFile(root: root)
        let dod = root.appendingPathComponent(".dde/definition-of-done.json")
        try checkLegacyDefinitionFile(dod, root: root)
        try checkDamagedDefinitionFile(dod, root: root, withCustom: withCustom)
        checkNewerDefinitionFile(dod, root: root, withCustom: withCustom)
        checkDefinitionPrompt(standard)
    }

    func testHandoffPromptsRespectRecordedAnswers() {
        func expectTrue(_ name: String, _ condition: Bool, line: UInt = #line) {
            XCTAssertTrue(condition, name, line: line)
        }
        let path = "docs/features/csv-export"
        for backend in ["claude", "codex", "cline", "copilot"].map { CLITool(rawValue: $0)! } {
            let p = HandoffPrompt.feature(path, tool: backend)
            let who = backend.rawValue
            expectTrue("\(who): feature prompt names the folder", p.contains(path))
            expectTrue("\(who): feature prompt is one line (pasted and submitted at once)", !p.contains("\n"))
            for record in ["questions/", "decisions/", "findings/", "discussion.md"] {
                expectTrue("\(who): feature prompt names \(record)", p.contains(record))
            }
            expectTrue("\(who): answers are binding and not asked again", p.contains("binding") && p.contains("do not ask them again"))
            expectTrue("\(who): new answers are written back", p.contains("back into the specification"))
            expectTrue("\(who): no open invitation to ask anything", !p.contains("ask any question if you are in doubt"))
            let b = HandoffPrompt.bug("docs/bugs/BUG-011-x.md", tool: backend)
            expectTrue("\(who): bug prompt names the report", b.contains("docs/bugs/BUG-011-x.md"))
            expectTrue("\(who): bug prompt keeps reproduce / root cause / verify", b.contains("reproduce") && b.contains("root cause") && b.contains("verify"))
            expectTrue("\(who): bug clarifications are binding", b.contains("## Clarifications") && b.contains("do not ask them again"))
            expectTrue("\(who): bug prompt is one line", !b.contains("\n"))
        }
        expectTrue("claude feature prompt is a /goal", HandoffPrompt.feature(path, tool: CLITool(rawValue: "claude")!).hasPrefix("/goal "))
        expectTrue("codex feature prompt is a /goal", HandoffPrompt.feature(path, tool: CLITool(rawValue: "codex")!).hasPrefix("/goal "))
        expectTrue("copilot feature prompt is an autopilot objective", HandoffPrompt.feature(path, tool: CLITool(rawValue: "copilot")!).hasPrefix("/autopilot "))
        expectTrue("cline feature prompt sets a task goal", HandoffPrompt.feature(path, tool: CLITool(rawValue: "cline")!).hasPrefix("Goal for this Cline task:"))
        expectTrue("antigravity feature prompt is a /goal", HandoffPrompt.feature(path, tool: CLITool(rawValue: "antigravity")!).hasPrefix("/goal "))
        // Fix with AI: every assistant with a goal command gets the bug as its goal; one without (Cline) the plain request.
        for (name, command) in [("claude", "/goal "), ("codex", "/goal "), ("antigravity", "/goal "), ("copilot", "/autopilot ")] {
            expectTrue("\(name) bug prompt is \(command)fix the bug", HandoffPrompt.bug("x.md", tool: CLITool(rawValue: name)!).hasPrefix(command + "fix the bug"))
        }
        expectTrue("cline bug prompt is the plain request", HandoffPrompt.bug("x.md", tool: CLITool(rawValue: "cline")!).hasPrefix("Fix the bug described in x.md"))
        // A goal of the person's own words, for markview_agent_send.
        expectTrue("claude goal is /goal <text>", HandoffPrompt.goal("tests pass", tool: CLITool(rawValue: "claude")!) == "/goal tests pass")
        expectTrue("codex goal is /goal <text>", HandoffPrompt.goal("tests pass", tool: CLITool(rawValue: "codex")!) == "/goal tests pass")
        expectTrue("copilot goal is /autopilot <text>", HandoffPrompt.goal("tests pass", tool: CLITool(rawValue: "copilot")!) == "/autopilot tests pass")
        expectTrue("antigravity goal is /goal <text>", HandoffPrompt.goal("tests pass", tool: CLITool(rawValue: "antigravity")!) == "/goal tests pass")
        expectTrue("cline goal is a task goal", HandoffPrompt.goal("tests pass", tool: CLITool(rawValue: "cline")!).hasPrefix("Goal for this Cline task: tests pass"))
    }

    func testPrototypeHandoffDraftAndDiff() {
        let changes = prototypeHandoffChanges()
        let draft = PrototypeHandoff.draft(prototypeTitle: "Shop", slug: "shop", version: 7, changes: changes)!
        checkHandoffDraft(draft)
        checkHandoffShots(draft)
        checkHandoffFeatureText(draft)
        checkHandoffCriteria(draft)
        let drawn = checkedHandoffBrief(draft: draft, changes: changes)
        checkHandoffDescriptionPrompt(drawn)
        checkHandoffDescriptionAnswer()
        checkHandoffLineDiff()
        checkHandoffFeaturePlan(drawn)
        checkHandoffUnitDiff()
    }
}

private extension EditorHostTests {
    func checkStandardGoalText(_ standard: DefinitionOfDone) {
        expectTrue("standard has the built-in items", standard.items.count == DefinitionOfDone.builtIn.count && standard.items.count >= 10)
        expectTrue("ids are unique", Set(standard.items.map(\.id)).count == standard.items.count)
        let text = standard.goalText()
        expectTrue("goal text is one line", !text.contains("\n"))
        expectTrue("required items are numbered", text.contains("(1) ") && text.contains("(2) "))
        expectTrue("branch from origin/main is required", text.contains("origin/main"))
        expectTrue("CI green is required", text.contains("CI checks"))
        expectTrue("issues are in step", text.contains("GitHub issues"))
        expectTrue("merge is asked, not required", text.contains("Ask me before you do any of these") && text.contains("Merge the pull request once"))
        expectTrue("skipped items are named as not part of the goal", text.contains("Not part of this goal") && text.contains("Build and deploy"))
        expectTrue("skipped wording is not given as an instruction", !text.contains("deploy it the way this project does"))
        expectTrue("a checklist with evidence is asked for at the end", text.contains("checklist") && text.contains("evidence"))
    }

    /// Switching items, then custom items and empty ones. Returns the checklist with the custom items.
    func checkedCustomGoalText(_ standard: DefinitionOfDone) -> DefinitionOfDone {
        // Switching items.
        var custom = standard
        for i in custom.items.indices where custom.items[i].id == "deploy" { custom.items[i].mode = .require }
        for i in custom.items.indices where custom.items[i].id == "ci" { custom.items[i].mode = .skip }
        let t2 = custom.goalText()
        expectTrue("deploy now required", t2.contains("deploy it the way this project does"))
        expectTrue("ci skipped", !t2.contains("Wait for the pull request's CI checks") && t2.contains("CI is green"))

        // Custom items and empty ones.
        var withCustom = standard
        withCustom.items.append(DoneItem(id: "x1", title: "Changelog", instruction: "Add an entry to CHANGELOG.md", mode: .require, custom: true))
        withCustom.items.append(DoneItem(id: "x2", title: "Empty", instruction: "   ", mode: .require, custom: true))
        withCustom.items.append(DoneItem(id: "x3", title: "Skipped custom", instruction: "Do something odd", mode: .skip, custom: true))
        let t3 = withCustom.goalText()
        expectTrue("custom required item is added with a full stop", t3.contains("Add an entry to CHANGELOG.md."))
        expectTrue("empty custom item is ignored", !t3.contains("Empty"))
        expectTrue("skipped custom item is dropped silently", !t3.contains("Do something odd") && !t3.contains("Skipped custom"))
        expectTrue("nothing set gives no text", DefinitionOfDone(items: []).goalText().isEmpty)
        expectTrue("all skipped gives only the not-part list", {
            var d = standard
            for i in d.items.indices { d.items[i].mode = .skip }
            let g = d.goalText()
            return g.hasPrefix("Not part of this goal") && !g.contains("Definition of done")
        }())
        return withCustom
    }

    func checkDefinitionRoundTrip(_ withCustom: DefinitionOfDone, root: URL) {
        expectTrue("no file: standard", DefinitionOfDone.load(root: root) == .standard)
        expectTrue("no project: standard", DefinitionOfDone.load(root: nil) == .standard)
        do { try withCustom.save(root: root) } catch { expectTrue("save: \(error)", false) }
        let loaded = DefinitionOfDone.load(root: root)
        expectTrue("round trip keeps the custom item", loaded.items.contains { $0.id == "x1" && $0.custom && $0.mode == .require })
        expectTrue("round trip keeps a changed mode", loaded.items.first { $0.id == "merge" }?.mode == .ask)
        expectTrue("file is where the app looks", FileManager.default.fileExists(atPath: root.appendingPathComponent(".dde/definition-of-done.json").path))
    }

    /// An older file lacks a newer built-in item and has outdated wording.
    func checkOlderDefinitionFile(root: URL) {
        let old = DefinitionOfDone(items: [DoneItem(id: "branch", title: "old title", instruction: "old words", mode: .skip),
                                           DoneItem(id: "gone", title: "Removed built-in", instruction: "x", mode: .require)])
        let merged = DefinitionOfDone.merged(old)
        expectTrue("old file: the choice is kept", merged.items.first { $0.id == "branch" }?.mode == .skip)
        expectTrue("old file: wording follows the app", merged.items.first { $0.id == "branch" }?.instruction.contains("origin/main") == true)
        expectTrue("old file: new built-ins appear", merged.items.count == DefinitionOfDone.builtIn.count)
        expectTrue("old file: a removed built-in does not linger", !merged.items.contains { $0.id == "gone" })
        try? Data("not json".utf8).write(to: root.appendingPathComponent(".dde/definition-of-done.json"))
        expectTrue("a broken file falls back to standard", DefinitionOfDone.load(root: root) == .standard)
    }

    /// The file is a schema-versioned store (AR-36): a saved checklist is in an envelope; a file written before it still loads; a file
    /// that cannot be read is never replaced without a backup; a newer file is never replaced.
    func checkLegacyDefinitionFile(_ dod: URL, root: URL) throws {
        let legacyFixture = """
        {
          "items" : [
            { "custom" : false, "id" : "branch", "instruction" : "old words", "mode" : "skip", "title" : "old title" },
            { "custom" : false, "id" : "merge", "instruction" : "old merge words", "mode" : "ask", "title" : "Merge" },
            { "custom" : true, "id" : "x9", "instruction" : "Add an entry to CHANGELOG.md", "mode" : "require", "title" : "Changelog" }
          ]
        }
        """
        StoreFixture.write(legacyFixture, to: dod)
        let upgraded = DefinitionOfDone.load(root: root)
        expectTrue("legacy file: the person's choices and custom item survive the upgrade",
              upgraded.items.first { $0.id == "branch" }?.mode == .skip && upgraded.items.first { $0.id == "merge" }?.mode == .ask
              && upgraded.items.contains { $0.id == "x9" && $0.custom && $0.mode == .require })
        expectTrue("legacy file: it is left as written until a save", StoreFixture.envelope(dod) == nil)
        try upgraded.save(root: root)
        expectTrue("legacy file: the next save writes the envelope", StoreFixture.envelope(dod)?.schema == 1)
        expectTrue("legacy file: the envelope reloads to the same checklist", DefinitionOfDone.load(root: root) == upgraded)
        expectTrue("legacy file: nothing was damaged, so no backup", StoreFixture.backups(of: dod).isEmpty)
    }

    func checkDamagedDefinitionFile(_ dod: URL, root: URL, withCustom: DefinitionOfDone) throws {
        let damaged = "{ \"items\": [ truncated"
        StoreFixture.write(damaged, to: dod)
        expectTrue("damaged file: the standard checklist is used in memory", DefinitionOfDone.load(root: root) == .standard)
        expectTrue("damaged file: loading does not touch it", StoreFixture.bytes(dod) == Data(damaged.utf8) && StoreFixture.backups(of: dod).isEmpty)
        try withCustom.save(root: root)
        expectTrue("damaged file: a save keeps the old bytes in a dated backup",
              StoreFixture.backups(of: dod).count == 1 && StoreFixture.bytes(StoreFixture.backups(of: dod)[0]) == Data(damaged.utf8))
        expectTrue("damaged file: and writes the new checklist", DefinitionOfDone.load(root: root).items.contains { $0.id == "x1" })
    }

    func checkNewerDefinitionFile(_ dod: URL, root: URL, withCustom: DefinitionOfDone) {
        let newer = StoreFixture.newerFile(payload: #"{"items":[],"somethingNew":true}"#)
        StoreFixture.write(newer, to: dod)
        expectTrue("newer file: it is not used", DefinitionOfDone.loadIfPresent(root: root) == nil)
        var refused = false
        do { try withCustom.save(root: root) } catch SchemaStoreError.newerSchemaVersion { refused = true } catch {}
        expectTrue("newer file: a save is refused and the file stays as it is", refused && StoreFixture.bytes(dod) == Data(newer.utf8))
        expectTrue("newer file: the policy readers see a declared checklist with no item set", DefinitionOfDone.policyData(root: root) == Data("{}".utf8))
    }

    func checkDefinitionPrompt(_ standard: DefinitionOfDone) {
        let prompt = HandoffPrompt.feature("docs/features/x", tool: CLITool(rawValue: "claude")!, done: standard)
        expectTrue("prompt keeps the objective and adds the checklist", prompt.hasPrefix("/goal Implement what docs/features/x") && prompt.contains("Definition of done"))
        expectTrue("prompt stays on one line", !prompt.contains("\n"))
        expectTrue("prompt without a checklist is unchanged", HandoffPrompt.feature("docs/features/x", tool: CLITool(rawValue: "claude")!) == HandoffPrompt.feature("docs/features/x", tool: CLITool(rawValue: "claude")!, done: DefinitionOfDone(items: [])))
    }

    var handoffTradeItem: PrototypeHandoff.Item {
        PrototypeHandoff.Item(id: "trade", name: "Trade", kind: .screen, files: ["screens/trade.js"], components: ["src/Trade.tsx"], alsoChangedInCode: ["src/Trade.tsx"])
    }

    func prototypeHandoffChanges() -> PrototypeHandoff.Changes {
        let entries = [PrototypeFiles.Entry(version: 5, instruction: "Bigger trade button", summary: "The button is larger.", date: Date()),
                       PrototypeFiles.Entry(version: 6, instruction: "Show strikes in a column", summary: "", date: Date())]
        let trade = handoffTradeItem
        let shell = PrototypeHandoff.Item(id: "shell", name: "Shell", kind: .foundation, files: ["styles.css"], components: [], alsoChangedInCode: [])
        let badge = PrototypeHandoff.Item(id: "src/ui/Badge.tsx", name: "Badge", kind: .component, files: ["components/badge.html"], components: [], alsoChangedInCode: [])
        let changes = PrototypeHandoff.Changes(baselineVersion: 3, items: [trade, shell, badge], history: entries, codeChanged: ["src/Trade.tsx"])
        return changes
    }

    /// The draft: one unit per change, the fallback text, nothing without a baseline or changes.
    func checkHandoffDraft(_ draft: PrototypeHandoff.Draft) {
        let trade = handoffTradeItem
        expectTrue(draft.units.map(\.id) == ["trade", "shell", "src/ui/Badge.tsx"] && draft.baselineVersion == 3 && draft.version == 7, "a unit per changed screen, component and the shell")
        expectTrue(draft.units.allSatisfy { !$0.described && $0.before == .pending && $0.after == .pending }, "nothing is described or photographed yet")
        expectTrue(draft.units[0].changes.count == 3 && draft.units[0].changes[0].contains("screens/trade.js")
              && draft.units[0].changes[1] == "Requested in the prototype (v5): Bigger trade button Result: The button is larger."
              && draft.units[0].changes[2] == "Requested in the prototype (v6): Show strikes in a column", "the fallback names the files and every request since the baseline")
        expectTrue(PrototypeHandoff.draft(prototypeTitle: "Shop", slug: "shop", version: 7, changes: .init(baselineVersion: nil, items: [trade], history: [], codeChanged: [])) == nil, "no baseline, no draft")
        expectTrue(PrototypeHandoff.draft(prototypeTitle: "Shop", slug: "shop", version: 7, changes: .init(baselineVersion: 3, items: [], history: [], codeChanged: [])) == nil, "nothing changed, no draft")
    }

    /// What to render and what to call the file.
    func checkHandoffShots(_ draft: PrototypeHandoff.Draft) {
        expectTrue(PrototypeHandoff.shotTarget(of: draft.units[0], componentPage: nil) == (screen: "trade", page: nil), "a screen is shown by its id")
        expectTrue(PrototypeHandoff.shotTarget(of: draft.units[1], componentPage: nil) == (screen: nil, page: nil), "the shell shows the first screen")
        expectTrue(PrototypeHandoff.shotTarget(of: draft.units[2], componentPage: "components/badge.html") == (screen: nil, page: "components/badge.html"), "a component is shown by its page")
        expectTrue(PrototypeHandoff.shotFileName(unitID: draft.units[2].id, side: "before") == "src-ui-badge-tsx-before.png" && PrototypeHandoff.shotFileName(unitID: draft.units[0].id, side: "after") == "trade-after.png", "file names are safe and apart")
        var odd = draft.units[0]; odd.id = "../../Ünï/ ??"
        expectTrue(PrototypeHandoff.shotFileName(unitID: odd.id, side: "after") == "ünï-after.png" || PrototypeHandoff.shotFileName(unitID: odd.id, side: "after") == "n-after.png", "an unsafe id stays inside the folder: \(PrototypeHandoff.shotFileName(unitID: odd.id, side: "after"))")
        odd.id = "///"
        expectTrue(PrototypeHandoff.shotFileName(unitID: odd.id, side: "before") == "unit-before.png", "an id with no letters still gets a name")
    }

    func checkHandoffFeatureText(_ draft: PrototypeHandoff.Draft) {
        let idea = PrototypeHandoff.featureIdea(draft)
        expectTrue(idea.contains("\"Shop\" prototype (v7)") && idea.contains("(v3)") && idea.contains("do not copy the prototype's markup") && idea.contains("Sync from code")
              && idea.contains("v5 \"Bigger trade button\"; v6 \"Show strikes in a column\""), "the idea says where it comes from, how to build and the way back")
        expectTrue(PrototypeHandoff.requirementTitle(draft.units[0]) == "Trade matches the prototype" && PrototypeHandoff.requirementTitle(draft.units[1]) == "The application shell matches the prototype"
              && PrototypeHandoff.requirementTitle(draft.units[2]) == "Badge component matches the prototype", "a title per kind of unit")
        expectTrue(PrototypeHandoff.requirementStatement(draft.units[0], draft: draft) == "The application shall show Trade as the \"Shop\" prototype v7 does, in the source component `src/Trade.tsx`.", "the statement names the component")
        expectTrue(PrototypeHandoff.requirementStatement(draft.units[1], draft: draft) == "The application shall show its shell as the \"Shop\" prototype v7 does.", "the shell statement has no component")
    }

    /// Criteria: the changes, the picture check when there is a picture, the conflict.
    func checkHandoffCriteria(_ draft: PrototypeHandoff.Draft) {
        var unit = draft.units[0]
        unit.changes = ["  Strikes: show them in a column. Check: five rows.  ", "", "Button: larger."]
        unit.after = .taken("docs/features/x/references/SRC-001-trade-after.png")
        let criteria = PrototypeHandoff.requirementCriteria(unit)
        expectTrue(criteria.count == 4 && criteria[0] == "Strikes: show them in a column. Check: five rows." && criteria[1] == "Button: larger."
              && criteria[2].contains("\"after\" picture of Trade") && criteria[3].contains("`src/Trade.tsx`") && criteria[3].contains("reconcile"), "criteria: trimmed changes, picture check, conflict: \(criteria)")
        unit.after = .skipped("no screen"); unit.alsoChangedInCode = []
        expectTrue(PrototypeHandoff.requirementCriteria(unit).count == 2, "no picture and no conflict: only the changes")
        unit.changes = []
        expectTrue(PrototypeHandoff.requirementCriteria(unit).isEmpty, "a unit with nothing to say has no criteria (the writer must handle that)")
    }

    /// The brief carries the draft. Returns the draft with changes and pictures.
    func checkedHandoffBrief(draft: PrototypeHandoff.Draft, changes: PrototypeHandoff.Changes) -> PrototypeHandoff.Draft {
        var drawn = draft
        drawn.units[0].changes = ["Strikes: show them in a column."]
        drawn.units[0].before = .taken("docs/f/before.png"); drawn.units[0].after = .taken("docs/f/after.png")
        let subject = PrototypeHandoff.BriefSubject(title: "Shop", reference: "mv://prototype/shop", version: 7, siteRelative: "docs/prototypes/shop/site")
        let plain = PrototypeHandoff.brief(for: subject, changes: changes)
        let rich = PrototypeHandoff.brief(for: subject, changes: changes, draft: drawn)
        expectTrue(rich.contains("  - Strikes: show them in a column.\n") && rich.contains("  - Pictures: before: `docs/f/before.png`, after: `docs/f/after.png`\n"), "the brief lists what to change and the pictures")
        expectTrue(plain == PrototypeHandoff.brief(for: subject, changes: changes, draft: nil)
              && rich.count > plain.count, "no draft: the brief is as before")
        return drawn
    }

    /// The description: schema, prompt.
    func checkHandoffDescriptionPrompt(_ drawn: PrototypeHandoff.Draft) {
        expectTrue((PrototypeHandoff.describeSchema["required"] as? [String]) == ["changes"], "the schema asks for the changes")
        let prompt = PrototypeHandoff.describePrompt(unit: drawn.units[0], draft: drawn, beforeFiles: ["docs/p/versions/v3/screens/trade.js"], afterFiles: ["docs/p/site/screens/trade.js"], diff: "- a\n+ b\n")
        expectTrue(prompt.contains("Trade") && prompt.contains("v3") && prompt.contains("v7") && prompt.contains("src/Trade.tsx") && prompt.contains("v5: Bigger trade button")
              && prompt.contains("`docs/p/versions/v3/screens/trade.js`") && prompt.contains("Picture before: `docs/f/before.png`") && prompt.contains("```diff\n- a\n+ b\n\n```"), "the prompt names the unit, versions, requests, files, pictures and the difference")
        let fresh = PrototypeHandoff.describePrompt(unit: drawn.units[1], draft: drawn, beforeFiles: [], afterFiles: ["docs/p/site/styles.css"], diff: "")
        expectTrue(fresh.contains("none (the unit is new)") && fresh.contains("(no textual difference)") && fresh.contains("The shell"), "a new unit and an empty difference are said")
    }

    /// The description: parser.
    func checkHandoffDescriptionAnswer() {
        let answer: [String: Any] = ["changes": [["where": "Chain header", "what": "Add a Strike column between the sides.", "check": "The strike is in the middle."],
                                                 ["where": "", "what": "Rename GO to Trade.", "check": ""], ["where": "x", "what": "  ", "check": "y"]]]
        expectTrue(PrototypeHandoff.parseDescription(answer) == ["Chain header: Add a Strike column between the sides. Check: The strike is in the middle.", "Rename GO to Trade."],
              "an answer becomes lines; an entry with no change is dropped: \(String(describing: PrototypeHandoff.parseDescription(answer)))")
        expectTrue(PrototypeHandoff.parseDescription(["changes": []]) == [] && PrototypeHandoff.parseDescription(["nope": 1]) == nil && PrototypeHandoff.parseDescription(nil) == nil, "empty is empty, a wrong shape is nil")
    }

    /// The line difference.
    func checkHandoffLineDiff() {
        expectTrue(PrototypeHandoff.lineDiff(before: "a\nb\nc", after: "a\nb\nc").isEmpty, "equal texts: no difference")
        let diff = PrototypeHandoff.lineDiff(before: "1\n2\n3\n4\n5\n6\n7\n8\n9\n10", after: "1\n2\n3\n4\nFIVE\n6\n7\n8\n9\n10", context: 1)
        expectTrue(diff == "…\n  4\n- 5\n+ FIVE\n  6\n", "one changed line with one line of context each side: \(diff.debugDescription)")
        let added = PrototypeHandoff.lineDiff(before: "a", after: "a\nb\nc", context: 0)
        expectTrue(added == "+ b\n+ c\n" || added == "…\n+ b\n+ c\n", "added lines: \(added.debugDescription)")
        let big = PrototypeHandoff.lineDiff(before: "", after: (0..<5000).map { "line \($0)" }.joined(separator: "\n"), limit: 500)
        expectTrue(big.count < 600 && big.hasSuffix("… (cut)"), "a long difference is cut")
    }

    /// The plan for the feature.
    func checkHandoffFeaturePlan(_ drawn: PrototypeHandoff.Draft) {
        var planned = drawn
        planned.units[1].changes = []
        let plan = PrototypeHandoff.featurePlan(planned)
        expectTrue(plan.title == "Match the code to the Shop prototype" && plan.provenance == "Created from prototype shop v7" && plan.requirements.count == 3, "the plan: title, provenance, a requirement per unit")
        expectTrue(plan.requirements[0].criteria.count == 3 && plan.requirements[1].criteria == ["The application shell in the application matches the prototype (v7)."]
              && !plan.requirements[2].criteria.isEmpty, "a requirement always has a criterion, even when nothing was described: \(plan.requirements[1].criteria)")
        expectTrue(plan.pictures.count == 2 && plan.pictures[0] == .init(unitID: "trade", side: "before", title: "Trade before (prototype v3)", file: "docs/f/before.png")
              && plan.pictures[1].title == "Trade after (prototype v7)", "a picture per taken shot, titled with the prototype version it shows")
        checkHandoffOverview(plan)
    }

    func checkHandoffOverview(_ plan: PrototypeHandoff.FeaturePlan) {
        expectTrue(plan.overview.hasPrefix("# Match the code to the Shop prototype\n\n## Idea\n\n") && plan.overview.contains("- Trade (screen): also changed in the code since the sync, reconcile\n")
              && plan.overview.contains("- Shell (shell)\n") && plan.overview.contains("- Badge (component)\n"), "the overview lists the units and the conflict")
        expectTrue(PrototypeHandoff.screenshotsSection([]) == "" && PrototypeHandoff.screenshotsSection([(title: "T before", link: "../references/SRC-001-t.png")]) == "\n## Screenshots\n\n**T before**\n\n![T before](../references/SRC-001-t.png)\n", "the screenshots section")
    }

    /// The files of a unit.
    func checkHandoffUnitDiff() {
        let files = ["a.js": ("1\n2", "1\nTWO"), "gone.js": ("x", nil as String?), "same.js": ("s", "s")]
        let fileDiff = PrototypeHandoff.unitDiff(files: ["same.js", "a.js", "gone.js", "new.js", "nothing.js"],
                                                 before: { files[$0]?.0 ?? ($0 == "new.js" ? nil : nil) },
                                                 after: { $0 == "new.js" ? "n" : ($0 == "same.js" ? "s" : files[$0]?.1 ?? nil) })
        expectTrue(fileDiff == "--- a.js\n  1\n- 2\n+ TWO\n--- gone.js\n(removed)\n- x\n--- new.js\n(new file)\n+ n\n", "a changed, a removed and a new file are told apart; an equal and a missing one are skipped: \(fileDiff.debugDescription)")
    }
}
