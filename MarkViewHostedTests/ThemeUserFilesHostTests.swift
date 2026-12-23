import XCTest
@testable import MarkView

private extension AppTheme { static let midnight = AppTheme("midnight") }

/// Theme files in temporary folders: the ones that can be used, the ones that cannot, and the limits.
struct ThemeFileChecks {
    let model: ThemeModelChecks
    private let workFolder: URL
    private let userFolder: URL
    let oceanNative = ##""bg":"#0B1620","bgSidebar":"#101F2C","text":"#E6EEF5","accent":"#4FC3F7""##
    let sandNative = ##""bg":"#FBF6EC","bgSidebar":"#F0E8D8","text":"#2B2A28","accent":"#9A4F1B""##

    private var library: ThemeLibrary { model.library }
    private var builtInFolder: URL { model.builtInFolder }
    private var everyBuiltIn: [AppTheme] { model.everyBuiltIn }

    init(model: ThemeModelChecks) {
        self.model = model
        let workFolder = FileManager.default.temporaryDirectory.appendingPathComponent("theme-model-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        self.workFolder = workFolder
        userFolder = workFolder.appendingPathComponent("themes", isDirectory: true)
        try! FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: workFolder) }

    private func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        model.check(condition, message, file: file, line: line)
    }
    private func ratio(_ a: ThemeColor, _ b: ThemeColor) -> String { model.ratio(a, b) }

    func write(_ name: String, _ text: String, in folder: URL? = nil) {
        try! Data(text.utf8).write(to: (folder ?? userFolder).appendingPathComponent(name))
    }
    private func themeJSON(_ id: String, native: String, extra: String = "") -> String { Self.themeJSON(id, native: native, extra: extra) }

    private static func themeJSON(_ id: String, native: String, extra: String = "") -> String {
        #"{"schema":1,"id":"\#(id)","name":"\#(id.capitalized)","summary":"A test theme","native":{\#(native)}\#(extra)}"#
    }

    func userThemes() {
        write("ocean.json", themeJSON("ocean", native: oceanNative))
        write("sand.json", themeJSON("sand", native: sandNative, extra: #","order":15,"picker":"listed""#))
        write("pinned.json", themeJSON("pinned", native: oceanNative, extra: ##","web":{"syn":{"keyword":"#FF00FF"},"t":{"codeBg":"#0A121A"}}"##))
        let withUser = ThemeLibrary.load(builtInFolder: builtInFolder, userFolder: userFolder)
        check(withUser.ignored.isEmpty, "valid user themes are not reported: \(withUser.ignored)")
        check(withUser.themes.count == everyBuiltIn.count + 3, "three user themes join the built-in ones")
        check(withUser.themes.map(\.order) == withUser.themes.map(\.order).sorted(), "the list is in order")
        check(withUser.themes.map(\.id).firstIndex(of: "sand") == 2, "order puts a user theme among the built-in ones (\(withUser.themes.map(\.id)))")
        check(withUser.themes.first { $0.id == "ocean" }?.source == .user(file: "ocean.json"), "a user theme knows its file")
        check(withUser.choices(current: .midnight).contains { $0.theme == AppTheme("ocean") && $0.name == "Ocean" }, "a user theme is a row of the picker")
        check(withUser.resolve(AppTheme("ocean"), systemIsDark: false).definition.id == "ocean", "a user theme resolves")
        checkUserDefinitions(withUser)
    }

    private func checkUserDefinitions(_ withUser: ThemeLibrary) {
        for id in ["ocean", "sand", "pinned"] { checkDerivedTheme(id, in: withUser) }
        check(withUser.definition("ocean")!.isDark && !withUser.definition("sand")!.isDark, "dark or light follows the background")
        let pinned = withUser.definition("pinned")!
        check(pinned.web.syn["keyword"]?.rgb == 0xFF00FF && pinned.web.t["codeBg"]?.rgb == 0x0A121A, "a token a file gives wins over derivation")
        check(pinned.web.syn["string"]?.rgb != 0xFF00FF && pinned.web.t["preBg"] == withUser.definition("ocean")!.web.t["preBg"],
              "the tokens it does not give are derived as for any other theme")
        check(withUser.definition("ocean")!.webPayload == ThemeLibrary.load(builtInFolder: builtInFolder, userFolder: userFolder).definition("ocean")!.webPayload,
              "the same file gives the same payload")
    }

    private func checkDerivedTheme(_ id: String, in withUser: ThemeLibrary) {
        let t = withUser.definition(id)!
        model.checkPayload(t)
        let p = ThemePalette.make(t)
        checkDerivedColours(of: p, id: id)
        checkDerivedTokens(of: t, on: p, id: id)
    }

    private func checkDerivedColours(of p: ThemePalette, id: String) {
        for (name, surface) in [("bg", p.bg), ("sidebar", p.bgSidebar), ("input", p.bgInput), ("hover", p.bgHover), ("active", p.bgActive)] {
            check(ThemeColor.contrast(p.text, surface) >= 4.5, "\(id): derived surface \(name) keeps the text readable (\(ratio(p.text, surface)))")
        }
        for (cn, c) in [("green", p.green), ("orange", p.orange), ("yellow", p.yellow), ("purple", p.purple), ("red", p.red), ("cyan", p.cyan), ("dim", p.textDim)] {
            check(ThemeColor.contrast(c, p.bg) >= 4.5 && ThemeColor.contrast(c, p.bgSidebar) >= 4.5, "\(id): derived \(cn) is readable on both backgrounds")
        }
    }

    private func checkDerivedTokens(of t: ThemeDefinition, on p: ThemePalette, id: String) {
        check(t.web.vars.isEmpty && t.web.ownAccentVars.isEmpty && t.web.chart == nil && !t.web.mermaidBuiltIn, "\(id): no exact page values")
        let codeBackgrounds = [t.web.t["codeBg"]!, t.web.t["preBg"]!]
        for group in [t.web.syn, t.web.structure] {
            for (key, value) in group where key != "count" {
                for background in codeBackgrounds {
                    check(ThemeColor.contrast(value, background) >= 4.5, "\(id): token \(key) reads on the code background (\(ratio(value, background)))")
                }
            }
        }
        for key in ["textSecondary", "textTertiary", "secondary", "danger", "success", "warning", "h2", "h3"] {
            check(ThemeColor.contrast(t.web.t[key]!, p.bg) >= 4.5, "\(id): t.\(key) reads on the page background (\(ratio(t.web.t[key]!, p.bg)))")
        }
    }

    /// Files that cannot be used are reported with their reason, never skipped silently.
    func unusableFiles() {
        let problemFolder = workFolder.appendingPathComponent("problems", isDirectory: true)
        try! FileManager.default.createDirectory(at: problemFolder, withIntermediateDirectories: true)
        let good = oceanNative
        let problems = Self.problems(good: good)
        for item in problems { write(item.file, item.text, in: problemFolder) }
        write("notes.txt", "this is not a theme file", in: problemFolder)
        write("fine.json", themeJSON("fine", native: good), in: problemFolder)
        write("unreadable.json", themeJSON("unreadable", native: good), in: problemFolder)
        chmod(problemFolder.appendingPathComponent("unreadable.json").path, 0o000)
        let before = Dictionary(uniqueKeysWithValues: problems.map { ($0.file, try! Data(contentsOf: problemFolder.appendingPathComponent($0.file))) })
        let checked = ThemeLibrary.load(builtInFolder: builtInFolder, userFolder: problemFolder)
        checkReports(checked, problems: problems, in: problemFolder, before: before)
    }

    private static func problems(good: String) -> [(file: String, text: String, reason: String)] {
        func themeJSON(_ id: String, native: String, extra: String = "") -> String { ThemeFileChecks.themeJSON(id, native: native, extra: extra) }
        return [
            ("broken.json", "{ not json", "not a JSON object"),
            ("array.json", "[1, 2]", "not a JSON object"),
            ("noschema.json", #"{"id":"noschema","name":"X","native":{}}"#, "no schema version"),
            ("future.json", #"{"schema":2,"id":"future","name":"X","native":{}}"#, "newer"),
            ("zero.json", #"{"schema":0,"id":"zero","name":"X","native":{}}"#, "not a known version"),
            ("badid.json", themeJSON("Bad_Id", native: good), "lower-case letters"),
            ("mismatch.json", themeJSON("other", native: good), "named \"mismatch.json\""),
            ("noname.json", ##"{"schema":1,"id":"noname","native":{"bg":"#000000"}}"##, "\"name\""),
            ("nonative.json", #"{"schema":1,"id":"nonative","name":"X"}"#, "\"native\" is missing"),
            ("missingkey.json", themeJSON("missingkey", native: ##""bg":"#0B1620","bgSidebar":"#101F2C","text":"#E6EEF5""##), "native.accent"),
            ("badcolour.json", themeJSON("badcolour", native: ##""bg":"red","bgSidebar":"#101F2C","text":"#E6EEF5","accent":"#4FC3F7""##), "#RRGGBB"),
            ("shortcolour.json", themeJSON("shortcolour", native: ##""bg":"#000","bgSidebar":"#101F2C","text":"#E6EEF5","accent":"#4FC3F7""##), "#RRGGBB"),
            ("unknownnative.json", themeJSON("unknownnative", native: good + ##","glow":"#FFFFFF""##), "\"glow\""),
            ("unknowntop.json", themeJSON("unknowntop", native: good, extra: #","css":"body{display:none}""#), "unknown key \"css\""),
            ("lowtext.json", themeJSON("lowtext", native: ##""bg":"#202020","bgSidebar":"#242424","text":"#2A2A2A","accent":"#4FC3F7""##), "contrast"),
            ("lowaccent.json", themeJSON("lowaccent", native: ##""bg":"#0B1620","bgSidebar":"#101F2C","text":"#E6EEF5","accent":"#0C1722""##), "\"accent\""),
            ("cssvalue.json", themeJSON("cssvalue", native: good, extra: #","web":{"t":{"codeBg":"red; background:url(https://x.test/a)"}}"#), "#RRGGBB"),
            ("unknowntoken.json", themeJSON("unknowntoken", native: good, extra: ##","web":{"syn":{"glow":"#FFFFFF"}}"##), "\"glow\""),
            ("varsindata.json", themeJSON("varsindata", native: good, extra: ##","web":{"vars":{"--bg-primary":"#000000"}}"##), "only allowed in the themes that ship"),
            ("chartshort.json", themeJSON("chartshort", native: good, extra: ##","web":{"chart":["#000000"]}"##), "8 colours"),
            ("picker.json", themeJSON("picker", native: good, extra: #","picker":"hidden""#), "\"picker\""),
            ("order.json", themeJSON("order", native: good, extra: #","order":-1"#), "\"order\""),
            ("classic-dark.json", themeJSON("classic-dark", native: good), "built-in theme"),
            ("huge.json", themeJSON("huge", native: good, extra: #","summary":"\#(String(repeating: "x", count: 70_000))""#), "larger than"),
        ]
    }

    private func checkReports(_ checked: ThemeLibrary, problems: [(file: String, text: String, reason: String)], in problemFolder: URL,
                              before: [String: Data]) {
        check(checked.themes.map(\.id).contains("fine"), "a good file next to bad ones is used")
        check(checked.themes.count == everyBuiltIn.count + 1, "no bad file becomes a theme (\(checked.themes.count - everyBuiltIn.count) user themes)")
        for item in problems {
            let found = checked.ignored.first { $0.file == item.file }
            check(found != nil, "\(item.file) is reported, not skipped")
            check(found?.reason.contains(item.reason) == true, "\(item.file): the reason names the problem (wanted \"\(item.reason)\", got \"\(found?.reason ?? "-")\")")
        }
        check(checked.ignored.first { $0.file == "unreadable.json" }?.reason.contains("cannot be read") == true, "an unreadable file is reported")
        check(!checked.ignored.contains { $0.file == "notes.txt" || $0.file == "fine.json" }, "a file that is not .json is not a theme file, and a good one is not reported")
        check(checked.ignored.count == problems.count + 1, "exactly the bad files are reported (\(checked.ignored.map(\.file)))")
        for item in problems { check((try? Data(contentsOf: problemFolder.appendingPathComponent(item.file))) == before[item.file], "\(item.file) is left exactly as it was") }
        chmod(problemFolder.appendingPathComponent("unreadable.json").path, 0o644)
    }

    func limitsAndOddFolders() {
        let good = oceanNative
        let problemFolder = workFolder.appendingPathComponent("problems", isDirectory: true)
        let crowdedFolder = workFolder.appendingPathComponent("crowded", isDirectory: true)
        try! FileManager.default.createDirectory(at: crowdedFolder, withIntermediateDirectories: true)
        for number in 0..<(ThemeLibrary.userFileLimit + 2) {
            write(String(format: "t%03d.json", number), themeJSON(String(format: "t%03d", number), native: good), in: crowdedFolder)
        }
        let crowded = ThemeLibrary.load(builtInFolder: builtInFolder, userFolder: crowdedFolder)
        check(crowded.themes.count == everyBuiltIn.count + ThemeLibrary.userFileLimit, "no more than \(ThemeLibrary.userFileLimit) user files are read")
        check(crowded.ignored.count == 2 && crowded.ignored.allSatisfy { $0.reason.contains("more than \(ThemeLibrary.userFileLimit)") }, "the files beyond the limit are reported")
        check(ThemeLibrary.load(builtInFolder: builtInFolder, userFolder: workFolder.appendingPathComponent("absent")).ignored.isEmpty, "a missing themes folder is not a problem")
        check(ThemeLibrary.load(builtInFolder: builtInFolder, userFolder: problemFolder.appendingPathComponent("fine.json")).ignored.count == 1,
              "a themes 'folder' that is a file is reported")
        let noBuiltIn = ThemeLibrary.load(builtInFolder: nil, userFolder: nil)
        check(noBuiltIn.themes.isEmpty && noBuiltIn.ignored.count == 1, "an app without its built-in folder says so")
    }

    /// Adding a built-in theme is adding one file.
    func addingABuiltInTheme() {
        let extendedFolder = workFolder.appendingPathComponent("builtin", isDirectory: true)
        try! FileManager.default.copyItem(at: builtInFolder, to: extendedFolder)
        write("aurora.json", themeJSON("aurora", native: ##""bg":"#10201C","bgSidebar":"#162A25","text":"#E3F2EC","accent":"#5CE0B8""##, extra: ##","order":165"##), in: extendedFolder)
        let extended = ThemeLibrary.load(builtInFolder: extendedFolder, userFolder: nil)
        check(extended.themes.count == library.themes.count + 1 && extended.ignored.isEmpty, "one more file is one more theme")
        check(extended.themes.last?.id == "aurora", "it is listed in its place with nothing else edited")
        check(extended.choices(current: .midnight).map(\.theme.id).last == "aurora", "and it is a row of the picker")
        let aurora = ThemePalette.make(extended.definition("aurora")!)
        check(aurora.isDark && ThemeColor.contrast(aurora.text, aurora.bg) >= 4.5, "and it draws")
    }
}
