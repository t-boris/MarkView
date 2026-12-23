import CryptoKit
import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeFilesHostTests {
    func checkShellAndComponentPrompts() {
        checkSplitShellPrompts()
        checkComponentPrompts()
    }

    func checkSplitShellPrompts() {
        let shell = PrototypePrompts.shellSystem(language: "")
        let styles = PrototypePrompts.stylesSystem(language: "")
        check(shell.contains("exactly two files: index.html and app.js") && shell.contains("not styles.css"),
              "the shell part writes index.html and app.js only")
        check(styles.contains("exactly one file: styles.css") && styles.contains("Write only styles.css"),
              "the styles part writes styles.css only")
        for part in [shell, styles] {
            check(part.contains("`card-header`") && part.contains("`field-error`") && part.contains("`pagination`"),
                  "both parts share the same class contract")
        }
        check(shell.contains("<!--SCREENS-->") && shell.contains("App.register({id, route, title, render(ctx)})"),
              "the shell part still carries the screen-script marker and the App API")
        check(styles.contains("tokens as CSS variables") && styles.contains("under 20 KB"),
              "the styles part still carries the design system and its budget")

        // Code-mode prompts carry the marker rule; requirements mode stays pinned above.
    }

    func checkComponentPrompts() {
        check(PrototypePrompts.codePlanSystem(language: "").contains("`components` (the component files among the evidence"), "code plan system asks for the components")
        check(PrototypePrompts.componentRule.contains("data-mv-component=\"<path>\"") && PrototypePrompts.componentRule.contains("never invent a marker"),
              "the marker rule names the attribute and forbids invented markers")
        check(PrototypePrompts.foundationPrompt(plan: "{plan}", failure: nil, mode: .code).contains(PrototypePrompts.componentRule), "code-mode foundation prompt carries the marker rule")
        check(!PrototypePrompts.foundationPrompt(plan: "{plan}", failure: nil).contains("data-mv-component"), "requirements-mode foundation prompt has no marker rule")
        let screen = PrototypeAI.PlannedScreen(id: "orders", name: "Orders", route: "/orders", purpose: "p", evidence: ["src/Orders.vue"],
                                               components: ["src/Orders.vue", "src/Badge.vue"])
        let prompt = PrototypePrompts.screenPrompt(plan: "{plan}", screen: screen, foundation: [], failure: nil, options: .init(mode: .code))
        check(prompt.contains(PrototypePrompts.componentRule) && prompt.contains("as the plan names them:\n- src/Orders.vue\n- src/Badge.vue\n"),
              "code-mode screen prompt carries the rule and the screen's components")
        check(!PrototypePrompts.screenPrompt(plan: "{plan}", screen: screen, foundation: [], failure: nil).contains("data-mv-component"), "requirements-mode screen prompt has no markers")
        let system = PrototypePrompts.componentSystem(language: " In French.")
        for phrase in ["isolated view of a source component", "`../styles.css`", "does not call `App.start()`", "<main id=\"component\">",
                       "data-mv-component", "Do not edit other files", "In French."] {
            check(system.contains(phrase), "component system says: \(phrase)")
        }
        let isolated = PrototypePrompts.componentPrompt(plan: "{plan}", view: .init(component: "src/Badge.vue", page: "components/src-badge-vue.html",
                                                                                  screens: [screen]),
                                                   foundation: [.init(path: "app.js", content: "x")], failure: "bad")
        for phrase in ["{plan}", "=== app.js ===\nx", "component `src/Badge.vue` as `components/src-badge-vue.html`",
                       "- Orders: screens/orders.js\n", "Read the component's source file `src/Badge.vue`", "Your previous answer was not usable:\nbad"] {
            check(isolated.contains(phrase), "component prompt says: \(phrase)")
        }
        check(PrototypePrompts.componentPrompt(plan: "{plan}", view: .init(component: "src/X.vue", page: "components/x.html", screens: []), foundation: [], failure: nil)
                .contains("No screen script names it"), "component prompt without screens sends the writer to the source")
        let pick = PrototypeAI.Pick(selector: "div", tag: "div", text: "t", html: "<div/>", screen: "#/orders", component: "src/Badge.vue")
        let revise = PrototypePrompts.revisePrompt(.init(instruction: "x", pick: pick), of: .init(siteRelative: "site", mode: .code))
        check(revise.contains("html: <div/>\nsource component: src/Badge.vue (the element"), "revise prompt names the picked element's component")
        var plain = pick
        plain.component = nil
        check(!PrototypePrompts.revisePrompt(.init(instruction: "x", pick: plain), of: .init(siteRelative: "site"))
                .contains("source component"), "no component, no component line")

        // BUG-051: a request for many files is revised file by file.
    }

    func checkRevisionAndAudit() throws {
        try checkApplyingInMemory()
        checkSweepAndRetryPrompts()
        checkSourceLanguageRule()
        checkStubScreens()
        checkAuditReport()
        checkClippedScreens()
        checkEmbeddedAndSplitPrompts()
    }

    func checkApplyingInMemory() throws {
        // `applying` is `apply` without the disk: the same rules, the same exactly-once edits, nothing written.
        let state = ["a.js": "one two", "b.js": "x"]
        let ok = try? PrototypeFiles.applying(.init(files: [.init(path: "c.css", content: "c")], edits: [.init(path: "a.js", find: "one", replace: "1")],
                                                    deletes: ["b.js"]), to: state)
        check(ok?.state == ["a.js": "1 two", "c.css": "c"] && ok?.touched == ["a.js", "c.css"] && ok?.removed == ["b.js"], "applying patches, adds and deletes in memory")
        check(state == ["a.js": "one two", "b.js": "x"], "applying leaves its input alone")
        do {
            _ = try PrototypeFiles.applying(.init(edits: [.init(path: "a.js", find: "o", replace: "0")]), to: state)
            check(false, "an edit whose text occurs twice is refused in memory")
        } catch let error as PrototypeFiles.Failure {
            check(error.localizedDescription.contains("occurs 2 times"), "an edit whose text occurs twice is refused in memory")
        } catch { check(false, "unexpected error \(error)") }
        do {
            _ = try PrototypeFiles.applying(.init(files: [.init(path: "../x.js", content: "")]), to: state)
            check(false, "a path outside the site is refused in memory")
        } catch { check(true, "a path outside the site is refused in memory") }
    }

    func checkSweepAndRetryPrompts() {
        // The files a first answer leaves in `remaining`: existing, not changed by the answer itself, once each, the prototype folder stripped.
        let targets = PrototypePrompts.sweepTargets(["a.js", " b.js ", "a.js", "p/site/c.css", "ghost.js", "../d.js", "e.js", 7] as [Any],
                                               siteRelative: "p/site", existing: ["a.js", "b.js", "c.css", "e.js"], touched: ["e.js"])
        check(targets == ["a.js", "b.js", "c.css"], "sweep targets: existing files once each, in order: \(targets)")
        check(PrototypePrompts.sweepTargets(nil, siteRelative: "p", existing: ["a"], touched: []).isEmpty
              && PrototypePrompts.sweepTargets("a.js", siteRelative: "p", existing: ["a.js"], touched: []).isEmpty, "no list, no targets")
        let file = PrototypeFiles.File(path: "screens/x.js", content: "const t = 'Привет';")
        let one = PrototypePrompts.sweepPrompt(instruction: "Translate", siteRelative: "p/site", file: file, priorFailure: nil)
        check(one.contains("this run revises one file of it, `screens/x.js`") && one.contains("=== screens/x.js ===\nconst t = 'Привет';\n")
              && one.hasSuffix("Reviewer's request:\nTranslate") && !one.contains("could not be applied"), "sweep prompt names the file and carries it whole")
        check(PrototypePrompts.sweepPrompt(instruction: "T", siteRelative: "p", file: file, priorFailure: "x: bad").contains("Your previous answer could not be applied:\nx: bad"),
              "sweep prompt carries the reason of a failed answer")
        // The reply to an empty answer is not the edits advice, and the default retry text is unchanged.
        let empty = PrototypePrompts.revisePrompt(.init(instruction: "x"), of: .init(siteRelative: "site"), after: .init(failure: "no summary.", isEmpty: true))
        check(empty.contains("Your previous answer was empty: no summary.") && !empty.contains("`find` text"), "retry text of an empty answer")
        check(PrototypeSchemas.reviseSchema["required"] as? [String] == ["summary", "screens", "files", "edits", "delete", "remaining"], "the schema requires remaining")

        // BUG-052: a prototype made from code keeps the labels of the original and is not translated.
    }

    func checkSourceLanguageRule() {
        let rule = PrototypePrompts.sourceLanguageRule
        check(PrototypePrompts.languageNote(explicit: "", mode: .code) == rule, "code mode on Document language gets the keep-the-source-language rule")
        check(PrototypePrompts.languageNote(explicit: "", mode: .requirements).isEmpty, "requirements mode on Document language gets nothing")
        // BUG-057: the global output language (Russian in Boris's settings) must not translate the labels of a reconstruction.
        let explicit = "\n\nWrite every label, text and message in the prototype in Russian."
        check(PrototypePrompts.languageNote(explicit: explicit, mode: .code) == rule, "an explicit output language does not replace the rule in code mode")
        check(PrototypePrompts.languageNote(explicit: explicit, mode: .requirements) == explicit, "an explicit output language still applies to a requirements prototype")
        check(!PrototypePrompts.languageNote(explicit: explicit, mode: .code).contains("Russian"), "the code-mode note never carries the chosen language")
        check(rule.hasPrefix("\n\n") && rule.contains("never translate them") && rule.contains("`lang` attribute of index.html")
              && rule.contains("`summary`, `assumptions`, `gaps`") && rule.contains("asks for another language overrides"),
              "the rule says what to copy, the lang attribute, the English summaries and that the reviewer can override it")
        // It reaches every prompt that writes visible text or saved prose: plan, foundation, screens, components and revisions.
        let note = PrototypePrompts.languageNote(explicit: "", mode: .code)
        let prompts: [(String, String)] = [
            ("code plan", PrototypePrompts.codePlanSystem(language: note)), ("data", PrototypePrompts.dataSystem(language: note)),
            ("shell", PrototypePrompts.shellSystem(language: note)), ("screen", PrototypePrompts.screenSystem(language: note)),
            ("component", PrototypePrompts.componentSystem(language: note)), ("revise", PrototypePrompts.reviseSystem(language: note)),
        ]
        for (name, text) in prompts { check(text.hasSuffix(rule), "the \(name) prompt ends with the language rule") }
        // Without a note the prompts are what they were (the pinned digests above stay valid).
        check(PrototypePrompts.screenSystem(language: PrototypePrompts.languageNote(explicit: "", mode: .requirements)) == PrototypePrompts.screenSystem(language: ""),
              "a requirements prototype's prompts are unchanged")

        // BUG-053: a stub or blank screen is not accepted and the preview audit reports what it finds.
    }

    func checkStubScreens() {
        // The stub of the strikedesk Settings screen: only a comment, 255 bytes, no App.register.
        let comment = "/* Экран настроек не реализован: требуется полностью изучить дочерние формы, их зависимости и правила сохранения. */"
        check(PrototypeAudit.stubProblem(id: "settings", content: comment) == "the file has no code, only comments or nothing", "a comment-only file is a stub")
        check(PrototypeAudit.stubProblem(id: "settings", content: "") != nil && PrototypeAudit.stubProblem(id: "settings", content: "  \n ") != nil,
              "an empty file is a stub")
        check(PrototypeAudit.stubProblem(id: "x", content: "const a = 1; // App.register({id: 'x', render() {}})")?.contains("never calls App.register") == true,
              "App.register inside a comment does not count")
        check(PrototypeAudit.stubProblem(id: "x", content: "App.register({id: 'x', route: '/x'});")?.contains("no render function") == true,
              "a screen without render is refused")
        check(PrototypeAudit.stubProblem(id: "x", content: "App.register({id: 'x', render() { return 'Not implemented yet'; }});")?.contains("placeholder") == true,
              "a short screen whose text says it is not implemented is a placeholder")
        check(PrototypeAudit.stubProblem(id: "x", content: "App.register({id: 'x', render() { return 'TODO'; }});") != nil, "TODO is a placeholder")
        check(PrototypeAudit.stubProblem(id: "home", content: "App.register({id: 'home', render() { return 'Home'; }});") == nil,
              "a short but real screen passes")
        let long = "App.register({id: 'big', render() { return '<input placeholder=\"Search\">' + " + String(repeating: "'<p>row</p>' + ", count: 40) + "''; }});"
        check(long.count > PrototypeAudit.placeholderLimit && PrototypeAudit.stubProblem(id: "big", content: long) == nil,
              "the word placeholder in a long screen is an attribute, not a stub")
        check(PrototypeAudit.stubProblem(id: "x", content: "// TODO later\nApp.register({id: 'x', render() { return 'Orders'; }});") == nil,
              "a TODO in a comment does not make a screen a stub")
        check(PrototypeAudit.withoutComments("a = 'http://x.y'; // c\nb = \"/* not a comment */\"; /* gone */ c") == "a = 'http://x.y'; \nb = \"/* not a comment */\";   c",
              "comments are removed and strings are kept")
    }

    func checkAuditReport() {
        // The report the page posts.
        let payload: [String: Any] = ["checked": 5, "skipped": 1, "problems": [
            ["id": "trade", "name": "Trade", "route": "/widgets/trade", "kind": "blank", "sample": ""],
            ["id": "settings", "name": "Settings", "route": "/settings", "kind": "error", "sample": "Не удалось загрузить данные."],
            ["id": "bad", "name": "Bad", "route": "/bad", "kind": "nonsense", "sample": ""]]]
        let report = PrototypeAudit.report(from: payload)
        check(report?.checked == 5 && report?.findings.map(\.id) == ["trade", "settings"], "unknown kinds are dropped: \(String(describing: report))")
        check(PrototypeAudit.report(from: ["error": "boom"]) == nil && PrototypeAudit.report(from: "text") == nil, "an error payload is no report")
        let blank = PrototypeAudit.message(for: report!.findings[0])
        check(blank.hasPrefix("Screen \"Trade\" (#/widgets/trade, screens/trade.js) renders nothing") && blank.contains("callback of App.load"), blank)
        check(PrototypeAudit.message(for: report!.findings[1]).contains("error card (\"Не удалось загрузить данные.\")"), "the error card message quotes the card")
        check(PrototypeAudit.message(for: PrototypeAudit.Finding(id: "a", name: "", route: "/a", kind: .loading, sample: "")).hasPrefix("Screen \"a\""),
              "a screen without a name is named by its id")
        check(PrototypeAudit.script.contains("window.__mvAudit") && PrototypeAudit.script.contains("App.plan") && PrototypeAudit.script.contains("/modals/"),
              "the script defines __mvAudit over App.plan and skips modal routes")
    }

    func checkClippedScreens() {
        // BUG-056: a screen whose content is in the page but clipped to zero height.
        let clipPayload: [String: Any] = ["checked": 2, "skipped": 0, "problems": [
            ["id": "option-desk", "name": "Option desk", "route": "/widgets/option-desk", "kind": "clipped", "sample": "Calls",
             "detail": "div.sd-option-desk__surface 0px < div.sd-option-desk 88px < div 88px < main#app-main 141px"]]]
        let clipReport = PrototypeAudit.report(from: clipPayload)
        check(clipReport?.findings.first?.kind == .clipped && clipReport?.findings.first?.detail.hasPrefix("div.sd-option-desk__surface 0px") == true,
              "the clipped kind and its heights are read from the report: \(String(describing: clipReport))")
        let clipped = PrototypeAudit.message(for: clipReport!.findings[0])
        check(clipped.hasPrefix("Screen \"Option desk\" (#/widgets/option-desk, screens/option-desk.js) has content that is in the page but cannot be seen")
              && clipped.contains("(\"Calls\")") && clipped.contains("div.sd-option-desk__surface 0px < div.sd-option-desk 88px")
              && clipped.contains("definite height") && clipped.contains("Keep the content"), clipped)
        check(!PrototypeAudit.message(for: PrototypeAudit.Finding(id: "a", name: "A", route: "/a", kind: .clipped, sample: "")).contains("Heights from"),
              "a clipped finding without heights does not print an empty list")
        check(PrototypeAudit.report(from: ["checked": 1, "problems": [["id": "x", "kind": "clipped", "detail": String(repeating: "x", count: 900)]]])?
            .findings.first?.detail.count == 300, "the heights are capped at 300 characters")
        check(PrototypeAudit.script.contains("function collapsed(") && PrototypeAudit.script.contains("kind = 'clipped'"),
              "the script measures collapsed boxes and reports clipped screens")
    }

    func checkEmbeddedAndSplitPrompts() {
        // The shell and host rules for widgets that size themselves with flex:1 or height:100%.
        check(PrototypePrompts.embeddedShellContract.contains("inside a box that has a definite height") && PrototypePrompts.embeddedShellContract.contains("collapses to 0 px"),
              "the embedded shell contract demands a definite height for the box that holds a widget")
        let hostPrompt = PrototypePrompts.screenPrompt(plan: "{}", screen: PrototypeAI.PlannedScreen(id: "desk", name: "Desk", route: "/", purpose: "", embedded: false),
                                                  foundation: [], failure: nil,
                                                  options: .init(mode: .code, hosted: [PrototypeAI.PlannedScreen(id: "w", name: "W", route: "/w", purpose: "", embedded: true)]))
        check(hostPrompt.contains("Give every panel that receives a widget a definite height"), "the host prompt asks for panels with a definite height")
        // The screen prompt tells the writer what made the strikedesk Trade screen blank.
        check(PrototypePrompts.screenSystem(language: "").contains("never the container that `App.load` returned"), "the screen prompt carries the App.load rule")
        check(PrototypePrompts.screenSystem(language: "").contains("(`root.replaceChildren(...)`, `root.innerHTML = ...`)"), "the screen prompt names the calls that remove the loader (BUG-062)")
        let notSplit = PrototypePrompts.revisePrompt(.init(instruction: "do"), of: .init(siteRelative: "p/site"), fanOut: false)
        check(notSplit.contains("answered in this one run") && notSplit.contains("leave `remaining` empty")
              && notSplit.range(of: "answered in this one run")!.lowerBound < notSplit.range(of: "Reviewer's request:")!.lowerBound,
              "a request that cannot fan out is told to leave remaining empty, before the request (BUG-062)")
        check(!PrototypePrompts.revisePrompt(.init(instruction: "do"), of: .init(siteRelative: "p/site")).contains("answered in this one run"),
              "a request that can fan out is not")

        // REQ-008: the target of a request.
    }
}
