import MarkViewCore
import XCTest
@testable import MarkView

private extension AppTheme {
    static let darcula = AppTheme("darcula"), midnight = AppTheme("midnight"), graphite = AppTheme("graphite")
    static let tokyoNight = AppTheme("tokyo-night"), carbonRed = AppTheme("carbon-red"), nord = AppTheme("nord")
    static let forest = AppTheme("forest"), paper = AppTheme("paper"), daylight = AppTheme("daylight")
    // The six presets made from the palettes of bonus.pdf (feature six-pdf-based-markview-themes).
    static let greatWave = AppTheme("the-great-wave"), matchaCafe = AppTheme("modern-matcha-cafe"), earthenWall = AppTheme("earthen-wall")
    static let springDawn = AppTheme("spring-dawn"), rainySeason = AppTheme("rainy-season"), mapleLeafHunting = AppTheme("maple-leaf-hunting")
    static let pdfPresets: [AppTheme] = [.greatWave, .matchaCafe, .earthenWall, .springDawn, .rainySeason, .mapleLeafHunting]
}

extension EditorHostTests {
    func testThemeModelAndStoredSettings() throws {
        let model = try ThemeModelChecks()
        defer { model.defaults.removeAll() }
        model.colourBasics()
        model.builtInCatalog()
        model.systemAndPickerResolution()
        model.pickerRows()
        model.webTokens()
        model.legibility()
        model.approvedBaseColours()
        model.pdfPresetColours()
        model.classicColours()
        model.accentOverrides()
        model.accentMemory()
        model.storedNames()
        let full = model.coding()
        model.startingSettings(full)

        let files = ThemeFileChecks(model: model)
        defer { files.remove() }
        files.userThemes()
        files.unusableFiles()
        files.limitsAndOddFolders()
        files.addingABuiltInTheme()
    }
}

/// The theme model over the shipped theme files.
struct ThemeModelChecks {
    let defaults = ThemeTestDefaults()
    let builtInFolder: URL
    let library: ThemeLibrary
    fileprivate let presets: [AppTheme]
    fileprivate let lightPresets: [AppTheme]
    fileprivate let classics: [AppTheme]
    let everyBuiltIn: [AppTheme]
    private let pink = ThemeColor(0xFF4D9A)
    private let tokenKeys: [String: Set<String>] = Dictionary(uniqueKeysWithValues: ThemeSchema.groups.map { ($0.key, Set($0.value)) })

    init() throws {
        let builtInFolder = try XCTUnwrap(ThemeCatalog.bundledFolder)
        let library = ThemeLibrary.load(builtInFolder: builtInFolder, userFolder: nil)
        let earlierPresets: [AppTheme] = [.darcula, .midnight, .graphite, .tokyoNight, .carbonRed, .nord, .forest, .paper, .daylight]
        let presets = earlierPresets + AppTheme.pdfPresets
        let lightPresets: [AppTheme] = [.paper, .daylight, .matchaCafe, .earthenWall, .springDawn]
        let classics: [AppTheme] = [.classicDark, .classicLight]
        let everyBuiltIn = classics + presets
        self.builtInFolder = builtInFolder
        self.library = library
        self.presets = presets
        self.lightPresets = lightPresets
        self.classics = classics
        self.everyBuiltIn = everyBuiltIn
    }

    func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message, file: file, line: line)
    }

    func ratio(_ a: ThemeColor, _ b: ThemeColor) -> String { String(format: "%.2f", ThemeColor.contrast(a, b)) }
    func def(_ id: String) -> ThemeDefinition { library.definition(id)! }
    func palette(_ theme: AppTheme, accent: ThemeColor? = nil) -> ThemePalette { ThemePalette.make(def(theme.id), accent: accent) }

    func colourBasics() {
        check(ThemeColor(hex: "#12ab34")?.rgb == 0x12AB34, "lower-case hex with # parses")
        check(ThemeColor(hex: "12AB34")?.hex == "#12AB34", "hex without # parses and prints upper case")
        for bad in ["", "#12", "zzzzzz", "#1234567", "12 456", "#12AB3G"] { check(ThemeColor(hex: bad) == nil, "'\(bad)' is not a colour") }
        check(abs(ThemeColor.contrast(ThemeColor(0x000000), ThemeColor(0xFFFFFF)) - 21) < 0.01, "black on white is 21:1")
        check(abs(ThemeColor.contrast(ThemeColor(0x777777), ThemeColor(0x777777)) - 1) < 0.001, "a colour on itself is 1:1")
        check(ThemeColor(0xFFFFFF).readableText.rgb == 0x000000 && ThemeColor(0x000000).readableText.rgb == 0xFFFFFF, "readable text flips")
        check(ThemeColor(0x000000).mixed(with: ThemeColor(0xFFFFFF), fraction: 0.5).rgb == 0x808080, "mixing halfway")
        check(ThemeColor(0xAB12CD).cssHex == "#ab12cd", "the pages get lower-case #rrggbb")
    }

    /// The catalog of built-in themes is the files in Resources/Themes.
    func builtInCatalog() {
        check(library.ignored.isEmpty, "no built-in theme file is ignored: \(library.ignored.map { "\($0.file): \($0.reason)" })")
        check(library.themes.map(\.id) == everyBuiltIn.map(\.id), "the built-in themes come in picker order: \(library.themes.map(\.id))")
        check(library.themes.allSatisfy { $0.source == .builtIn }, "every shipped theme is built in")
        check(Set(library.themes.map(\.name)).count == library.themes.count && library.themes.allSatisfy { !$0.summary.isEmpty }, "every theme has its own name and a summary")
        for t in lightPresets { check(!def(t.id).isDark, "\(t.id) is light even when macOS is dark") }
        for t in presets.filter({ !lightPresets.contains($0) }) + [.classicDark] { check(def(t.id).isDark, "\(t.id) is dark even when macOS is light") }
        check(!def("classic-light").isDark, "Classic Light is light")
    }

    func systemAndPickerResolution() {
        check(library.resolve(.system, systemIsDark: true).definition.id == "classic-dark" &&
              library.resolve(.system, systemIsDark: false).definition.id == "classic-light", "System draws Classic Dark or Classic Light")
        check(library.resolve(.system, systemIsDark: true).missing == nil, "System is never reported as missing")
        let gone = library.resolve(AppTheme("sunset"), systemIsDark: false)
        check(gone.definition.id == "classic-dark" && gone.missing == "sunset", "an id nobody has is shown as Classic Dark and named")
        check(library.resolve(.midnight, systemIsDark: false).definition.id == "midnight" && library.resolve(.midnight, systemIsDark: false).missing == nil,
              "a known theme resolves to itself")
    }

    func pickerRows() {
        let rowsMidnight = library.choices(current: .midnight)
        check(rowsMidnight.map(\.theme) == [.system] + presets, "picker lists System and every preset: \(rowsMidnight.map(\.id))")
        check(presets.count == 15 && rowsMidnight.dropFirst().map(\.name) == [
            "Darcula", "Midnight", "Graphite", "Tokyo Night", "Carbon Red", "Nord", "Forest", "Paper", "Daylight",
            "The Great Wave", "Modern Matcha Cafe", "Earthen Wall", "Spring Dawn", "Rainy Season", "Maple Leaf Hunting"],
              "the picker lists exactly the 15 bundled presets, the nine earlier ones first: \(rowsMidnight.map(\.name))")
        let rowsClassicLight = library.choices(current: .classicLight)
        check(rowsClassicLight.first?.theme == .classicLight && rowsClassicLight.count == presets.count + 2 &&
              !rowsClassicLight.contains { $0.theme == .classicDark } && !library.choices(current: .classicDark).contains { $0.theme == .classicLight },
              "each Classic is listed only while it is the active one")
        check(!rowsMidnight.contains { $0.theme == .classicDark || $0.theme == .classicLight }, "neither Classic is listed beside another active theme")
        let rowsClassic = library.choices(current: .classicDark)
        check(rowsClassic.first?.theme == .classicDark && rowsClassic.count == presets.count + 2, "Classic is listed while active")
        check(library.choices(current: .system).first?.theme == .system, "Classic is not listed while it is not active")
        check(rowsMidnight.first?.name == "System" && rowsMidnight.contains { $0.name == "Tokyo Night" }, "rows carry the names from the files")
        check(library.name(of: .tokyoNight) == "Tokyo Night" && library.name(of: .system) == "System" && library.name(of: AppTheme("x-y")) == "x-y",
              "the name of a theme, of System and of an unknown id")
    }

    /// Every theme file gives a native palette and complete web tokens.
    func webTokens() {
        for theme in library.themes { checkPayload(theme) }
        check(!def("classic-dark").web.vars.isEmpty && !def("classic-dark").web.ownAccentVars.isEmpty && def("classic-dark").web.mermaidBuiltIn &&
              def("classic-dark").web.chart?.count == 8, "Classic keeps its exact page values")
        check(presets.allSatisfy { def($0.id).web.vars.isEmpty && !def($0.id).web.mermaidBuiltIn }, "the presets state tokens only")
    }

    func checkPayload(_ theme: ThemeDefinition) {
        let id = theme.id
        let web = try! JSONSerialization.jsonObject(with: Data(theme.webPayload.utf8)) as! [String: Any]
        check(web["id"] as? String == id, "\(id): the payload names the theme")
        check(web["mode"] as? String == (theme.isDark ? "dark" : "light"), "\(id): the payload says dark or light")
        checkWebTokens(of: web, id: id)
        checkWebBaseColours(of: web, theme: theme)
    }

    private func checkWebTokens(of web: [String: Any], id: String) {
        for (group, keys) in tokenKeys {
            let tokens = web[group] as? [String: String] ?? [:]
            // The terminal's background, foreground, cursor and selection follow the accent and are worked out by the page, unless a theme states them.
            let required = group == "term" ? keys.subtracting(["background", "foreground", "cursor", "selectionBackground"]) : keys
            check(Set(tokens.keys).isSubset(of: keys) && required.isSubset(of: Set(tokens.keys)),
                  "\(id): web.\(group) has its tokens (missing \(required.subtracting(tokens.keys).sorted()))")
            for (key, value) in tokens where ThemeColor(hex: value) == nil || value != value.lowercased() || value.count != 7 {
                check(false, "\(id): web.\(group).\(key) is #rrggbb (\(value))")
            }
        }
    }

    private func checkWebBaseColours(of web: [String: Any], theme: ThemeDefinition) {
        let id = theme.id
        let base = web["base"] as? [String: String] ?? [:]
        let p = ThemePalette.make(theme)
        check(base["bg"] == p.bg.cssHex && base["panel"] == p.bgSidebar.cssHex && base["text"] == p.text.cssHex && base["accent"] == p.defaultAccent.cssHex,
              "\(id): the web base colours are the native ones (one definition)")
        check(!theme.webPayload.contains("\n") && !theme.webPayload.contains("<"), "\(id): the payload is one line of JSON without markup")
    }

    /// Legibility of every preset (criterion 6) and Classic's own text.
    func legibility() {
        for theme in everyBuiltIn { checkLegibility(of: theme) }
    }

    private func checkLegibility(of theme: AppTheme) {
        let p = palette(theme)
        let strict = !classics.contains(theme)
        for (name, surface) in [("bg", p.bg), ("sidebar", p.bgSidebar), ("input", p.bgInput), ("hover", p.bgHover), ("active", p.bgActive)] {
            check(ThemeColor.contrast(p.text, surface) >= 4.5, "\(theme.id) text on \(name) is \(ratio(p.text, surface))")
            check(ThemeColor.contrast(p.textBright, surface) >= 4.5, "\(theme.id) bright text on \(name) is \(ratio(p.textBright, surface))")
        }
        check(ThemeColor.contrast(p.text, p.selection) >= 4.5, "\(theme.id) text on selection is \(ratio(p.text, p.selection))")
        check(ThemeColor.contrast(p.onAccent, p.badge) >= 4.5, "\(theme.id) text on badge is \(ratio(p.onAccent, p.badge))")
        check(p.isDark == def(theme.id).isDark, "\(theme.id) palette dark flag matches")
        guard strict else { return }
        for (name, surface) in [("bg", p.bg), ("sidebar", p.bgSidebar)] {
            check(ThemeColor.contrast(p.textDim, surface) >= 4.5, "\(theme.id) dim text on \(name) is \(ratio(p.textDim, surface))")
            for (cn, c) in [("accent", p.blue), ("green", p.green), ("orange", p.orange), ("yellow", p.yellow),
                            ("purple", p.purple), ("red", p.red), ("cyan", p.cyan)] {
                check(ThemeColor.contrast(c, surface) >= 4.5, "\(theme.id) \(cn) on \(name) is \(ratio(c, surface))")
            }
        }
        check(ThemeColor.contrast(p.border, p.bg) >= 1.3, "\(theme.id) border is visible on the background (\(ratio(p.border, p.bg)))")
        check(ThemeColor.contrast(p.bgActive, p.bg) >= 1.15, "\(theme.id) the active row is distinguishable (\(ratio(p.bgActive, p.bg)))")
    }

    func approvedBaseColours() {
        let approved: [(AppTheme, UInt32, UInt32, UInt32, UInt32)] = [
            (.darcula, 0x2B2B2B, 0x323232, 0xE0E0E0, 0xE6A15C), (.midnight, 0x151C2B, 0x1D2738, 0xE5EBF5, 0x79B8FF),
            (.graphite, 0x202124, 0x2A2C30, 0xE8EAED, 0xB39DDB), (.paper, 0xFFFCF5, 0xF2EDE3, 0x292724, 0x315E9B),
            (.nord, 0x2E3440, 0x353C4A, 0xE5E9F0, 0x88C0D0), (.forest, 0x1E2A22, 0x26352B, 0xDDD8C0, 0xA7C080),
            (.daylight, 0xF7F9FC, 0xE8EDF4, 0x1F2933, 0x0F766E)]
        for (theme, bg, panel, text, accent) in approved {
            let n = def(theme.id).native
            check(n.bg.rgb == bg && n.bgSidebar.rgb == panel && n.text.rgb == text && n.accent.rgb == accent, "\(theme.id) keeps its approved base colours")
            let p = palette(theme)
            check(p.bg.rgb == bg && p.bgSidebar.rgb == panel && p.text.rgb == text && p.accent.rgb == accent, "\(theme.id) palette uses them")
        }
    }

    private typealias PDFPreset = (theme: AppTheme, dark: Bool, bg: UInt32, panel: UInt32, text: UInt32, accent: UInt32, swatches: [String: UInt32])

    /// The six presets of bonus.pdf (six-pdf-based-markview-themes REQ-002): the approved mode (DEC-006), the base colours, and the
    /// swatches of the palette's PDF page that the theme uses value for value; its other colours are shades derived from them.
    func pdfPresetColours() {
        let pdfPresets: [PDFPreset] = [
            (.greatWave, true, 0x2E3257, 0x29526E, 0xF0F0EC, 0xDFC5A4, ["bg": 0x2E3257, "bgSidebar": 0x29526E, "accent": 0xDFC5A4, "textBright": 0xFFFEF7]),
            (.matchaCafe, false, 0xFCFAF2, 0xEDECD4, 0x1C1C1C, 0x6B6E2A, ["bg": 0xFCFAF2, "text": 0x1C1C1C, "border": 0xB7BA6B]),
            (.earthenWall, false, 0xF2EFE7, 0xDDD4C0, 0x1C1C1C, 0x965042, ["bgSidebar": 0xDDD4C0, "accent": 0x965042]),
            (.springDawn, false, 0xFEEEED, 0xEFCFE3, 0x1C1C1C, 0x9C3D4F,
             ["bg": 0xFEEEED, "bgActive": 0xFCC9B9, "border": 0xF5B199, "bgInput": 0xF6BFBC, "bgSidebar": 0xEFCFE3]),
            (.rainySeason, true, 0x1D262C, 0x26323A, 0xDDE1E4, 0x78C2C4, ["bgActive": 0x4C6473, "accent": 0x78C2C4, "text": 0xDDE1E4, "green": 0x5DAC81]),
            (.mapleLeafHunting, true, 0x261502, 0x351D03, 0xF4E8D6, 0xF8B500, ["red": 0xEC6D51, "orange": 0xE08A1E, "accent": 0xF8B500, "bgActive": 0x6A3906])]
        check(pdfPresets.map(\.theme) == AppTheme.pdfPresets, "every PDF-based preset has its colours checked")
        for preset in pdfPresets { checkPDFColours(preset) }
    }

    private func checkPDFColours(_ preset: PDFPreset) {
        let id = preset.theme.id, d = def(id), n = d.native
        check(d.isDark == preset.dark && library.resolve(preset.theme, systemIsDark: !preset.dark).definition.isDark == preset.dark,
              "\(id) is \(preset.dark ? "dark" : "light") whatever macOS is set to")
        check(n.bg.rgb == preset.bg && n.bgSidebar.rgb == preset.panel && n.text.rgb == preset.text && n.accent.rgb == preset.accent, "\(id) keeps its base colours")
        let roles: [String: ThemeColor] = ["bg": n.bg, "bgSidebar": n.bgSidebar, "bgInput": n.bgInput, "bgActive": n.bgActive, "text": n.text,
                                           "textBright": n.textBright, "border": n.border, "accent": n.accent, "green": n.green,
                                           "orange": n.orange, "red": n.red]
        for (role, swatch) in preset.swatches {
            check(roles[role]?.rgb == swatch, "\(id): \(role) is the palette's \(ThemeColor(swatch).hex) (got \(roles[role]?.hex ?? "nothing"))")
        }
        let p = palette(preset.theme)
        check(p.bg.rgb == preset.bg && p.bgSidebar.rgb == preset.panel && p.text.rgb == preset.text && p.accent.rgb == preset.accent,
              "\(id): the palette draws them")
    }

    func classicColours() {
        let cd = palette(.classicDark), cl = palette(.classicLight)
        check(cd.bg.rgb == 0x1E1E1E && cd.bgSidebar.rgb == 0x252526 && cd.blue.rgb == 0x569CD6 && cd.badge.rgb == 0x007ACC && cd.selection.rgb == 0x264F78,
              "Classic Dark keeps the VS Code Dark+ colours")
        check(cl.bg.rgb == 0xFFFFFF && cl.bgSidebar.rgb == 0xF3F3F3 && cl.cyan.rgb == 0x0070C1 && cl.selection.rgb == 0xADD6FF,
              "Classic Light keeps the Light+ colours")
    }

    func accentOverrides() {
        let plain = palette(.midnight)
        let pink = ThemeColor(0xFF4D9A)
        let custom = palette(.midnight, accent: pink)
        check(custom.accent == pink && custom.badge == pink, "the accent override is the accent and the badge fill")
        check(custom.selection != plain.selection, "the selection follows the accent")
        check(custom.defaultAccent.rgb == 0x79B8FF, "the default accent is still known")
        let dark = palette(.midnight, accent: ThemeColor(0x101828))
        check(ThemeColor.contrast(dark.blue, dark.bg) >= 4.5 && ThemeColor.contrast(dark.blue, dark.bgSidebar) >= 4.5,
              "an unreadable accent is lightened where it is text (\(ratio(dark.blue, dark.bg)))")
        let pale = palette(.paper, accent: ThemeColor(0xFFF2B0))
        check(ThemeColor.contrast(pale.blue, pale.bg) >= 4.5, "a pale accent on Paper is darkened where it is text (\(ratio(pale.blue, pale.bg)))")
        check(ThemeColor.contrast(pale.onAccent, pale.badge) >= 4.5, "text on a pale badge is readable")
        let paleDay = palette(.daylight, accent: ThemeColor(0xFFF2B0))
        check(ThemeColor.contrast(paleDay.blue, paleDay.bg) >= 4.5 && ThemeColor.contrast(paleDay.blue, paleDay.bgSidebar) >= 4.5,
              "a pale accent on Daylight is darkened where it is text (\(ratio(paleDay.blue, paleDay.bg)))")
        let darkForest = palette(.forest, accent: ThemeColor(0x14301C))
        check(ThemeColor.contrast(darkForest.blue, darkForest.bg) >= 4.5, "a dark accent on Forest is lightened where it is text (\(ratio(darkForest.blue, darkForest.bg)))")
        check(palette(.classicDark, accent: pink).blue != palette(.classicDark).blue, "Classic takes an accent too")
    }

    func accentMemory() {
        var s = WindowThemeSettings(theme: .midnight)
        s.setAccent(ThemeColor(0xFF0000))
        s.select(.paper)
        check(s.activeOverride == nil, "Paper starts with its default accent")
        s.setAccent(ThemeColor(0x00AA00))
        s.select(.midnight)
        check(s.activeOverride?.rgb == 0xFF0000, "returning to Midnight restores its accent")
        s.setAccent(nil)
        check(s.activeOverride == nil && s.accentOverride(for: .paper)?.rgb == 0x00AA00, "resetting clears only the active appearance")
        check(palette(.midnight, accent: s.activeOverride).accent.rgb == 0x79B8FF, "after a reset the default accent is in use")
        s.select(.system)
        check(ThemePalette.make(library.resolve(s.theme, systemIsDark: true).definition, accent: s.activeOverride).accent.rgb == 0x569CD6,
              "System uses the Classic accent")
    }

    /// Every value an earlier version wrote still decodes.
    func storedNames() {
        let oldNames: [(stored: String, id: String)] = [
            ("classicDark", "classic-dark"), ("classicLight", "classic-light"), ("darcula", "darcula"), ("midnight", "midnight"),
            ("graphite", "graphite"), ("tokyoNight", "tokyo-night"), ("carbonRed", "carbon-red"), ("nord", "nord"), ("forest", "forest"),
            ("paper", "paper"), ("daylight", "daylight"), ("system", "system")]
        for (stored, id) in oldNames { checkStoredName(stored, id: id) }
        check(AppTheme(stored: "tokyoNight") == .tokyoNight && AppTheme(stored: "tokyo-night") == .tokyoNight, "both spellings give the same theme")
        for bad in ["", "Has Space", "a_b", "-lead", "trail-", "a--b", String(repeating: "a", count: 41), "ABC"] {
            check(AppTheme(stored: bad) == nil, "'\(bad)' cannot be a theme id")
        }
        check(decode(##"{"theme":"ocean","accents":{"ocean":"#0A0B0C"}}"##)?.theme.id == "ocean", "a well-formed id with no theme behind it is kept")
    }

    private func checkStoredName(_ stored: String, id: String) {
        let decoded = decode(##"{"theme":"\##(stored)","accents":{"\##(stored)":"#123456"}}"##)
        check(decoded?.theme.id == id, "the stored name \(stored) is the theme \(id)")
        check(decoded?.accentOverride(for: AppTheme(id)) == ThemeColor(0x123456), "the accent stored under \(stored) is kept")
        if id != "system" { check(library.definition(id) != nil, "\(stored) still names a shipped theme") }
        let encoded = try! JSONEncoder().encode(WindowThemeSettings(theme: AppTheme(id)))
        check(String(decoding: encoded, as: UTF8.self).contains("\"\(id)\""), "\(id) is stored under its id")
    }

    func decode(_ json: String) -> WindowThemeSettings? { try? JSONDecoder().decode(WindowThemeSettings.self, from: Data(json.utf8)) }

    /// Returns the settings with two accents that the starting-settings checks remember.
    func coding() -> WindowThemeSettings {
        var full = WindowThemeSettings(theme: .graphite)
        full.setAccent(ThemeColor(0x123456))
        full.select(.paper)
        full.setAccent(ThemeColor(0xABCDEF))
        let data = try! JSONEncoder().encode(full)
        check((try? JSONDecoder().decode(WindowThemeSettings.self, from: data)) == full, "settings survive a round trip")
        for theme in [AppTheme.tokyoNight, .carbonRed, .nord, .forest, .daylight] + AppTheme.pdfPresets {
            let settings = WindowThemeSettings(theme: theme, accents: [theme: pink])
            let encoded = try! JSONEncoder().encode(settings)
            check((try? JSONDecoder().decode(WindowThemeSettings.self, from: encoded)) == settings, "\(theme.id) and its custom accent survive a relaunch")
        }
        check(decode(#"{"theme":"nope!","accents":{}}"#)?.theme == .classicDark, "a name that cannot be an id becomes Classic Dark")
        check(decode(##"{"theme":"paper","accents":{"paper":"#12","midnight":"#0A0B0C","x y":"#ffffff"}}"##)?.accents == [.midnight: ThemeColor(0x0A0B0C)],
              "unreadable accents and names that cannot be ids are dropped")
        check(decode(#"{"theme":"paper"}"#)?.theme == .paper, "a missing accents map is empty")
        check(decode(#"{"theme":3,"accents":[1]}"#)?.theme == .classicDark, "wrong types give the fallback")
        return full
    }

    /// Starting settings, upgrade and inheritance (criteria 4 and 5, DEC-004, DEC-005).
    func startingSettings(_ full: WindowThemeSettings) {
        func store() -> (ThemeSettingsStore, UserDefaults) {
            let d = defaults.make("theme-model-tests")
            return (ThemeSettingsStore(defaults: d), d)
        }
        var (st, d) = store()
        check(st.startingSettings().theme == .classicDark, "nothing saved (today's default) starts as Classic Dark")
        d.set("light", forKey: Setting.legacyTheme.name)
        check(st.startingSettings().theme == .classicLight, "a saved light setting stays light (Classic Light)")
        d.set("dark", forKey: Setting.legacyTheme.name)
        check(st.startingSettings().theme == .classicDark, "a saved dark setting stays dark (Classic Dark)")
        d.set("system", forKey: Setting.legacyTheme.name)
        check(st.startingSettings().theme == .classicDark, "a saved system setting keeps today's dark look")
        d.set("purple", forKey: Setting.legacyTheme.name)
        check(st.startingSettings().theme == .classicDark, "an unreadable legacy value falls back to Classic Dark")
        d.set(42, forKey: Setting.legacyTheme.name)
        check(st.startingSettings().theme == .classicDark, "a legacy value of the wrong type falls back to Classic Dark")
        checkRememberedSettings(full, st: &st, d: d)
    }

    private func checkRememberedSettings(_ full: WindowThemeSettings, st: inout ThemeSettingsStore, d: UserDefaults) {
        d.set("light", forKey: Setting.legacyTheme.name)
        st.remember(full)
        check(st.startingSettings() == full, "the last change wins over the legacy setting and keeps every accent (DEC-005)")
        var newWindow = st.startingSettings()
        newWindow.select(.darcula)
        newWindow.setAccent(ThemeColor(0x010203))
        check(st.startingSettings() == full, "changing a window does not change the stored value until it is remembered")
        st.remember(newWindow)
        check(st.startingSettings().accentOverride(for: .paper)?.rgb == 0xABCDEF && st.startingSettings().theme == .darcula,
              "the next window gets the newest theme with the whole collection")

        d.set(Data("not json".utf8), forKey: Setting.themeLastChanged.name)
        check(st.startingSettings().theme == .classicLight, "an unreadable last-changed record falls back to the legacy setting")
        d.set(Data(##"{"theme":"bo gus","accents":{"paper":"#112233"}}"##.utf8), forKey: Setting.themeLastChanged.name)
        check(st.startingSettings().theme == .classicLight, "a record that names no possible theme is not used")
        d.set(42, forKey: Setting.themeLastChanged.name)
        check(st.startingSettings().theme == .classicLight, "a record of the wrong type is not used")
    }
}
