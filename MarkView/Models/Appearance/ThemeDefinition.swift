import Foundation

// A theme as data (architecture review AR-32, DEC-001, DEC-003): one JSON file per theme, either bundled in `Resources/Themes/` or placed
// by a person in `~/Library/Application Support/MarkView/themes/`. This file holds the value a file becomes (`ThemeDefinition`) and the
// keys a file may carry; the rules a file must satisfy are in ThemeDefinition+Parsing.swift and the derivation of the web tokens a file
// leaves out is in ThemeDefinition+Web.swift. Foundation only. Loading from folders is `ThemeLibrary` (ThemeCatalog.swift).
//
// The file format (schema 1). Only `schema`, `id`, `name` and four native colours are required; the rest is derived:
//
//   {
//     "schema": 1,
//     "id": "nord",                       // lower-case letters, digits and hyphens; equals the file name without ".json"
//     "name": "Nord", "summary": "Arctic blue-grey with frost cyan",
//     "order": 70,                        // position in the picker (built-ins 10...160; the default 1000 lists after them)
//     "picker": "listed",                 // or "whileActive": shown in the picker only while it is the window's theme
//     "native": {                         // colours the native views draw with, "#RRGGBB"
//       "bg", "bgSidebar", "text", "accent"            required
//       "bgInput", "bgHover", "bgActive", "bgBanner", "textDim", "textBright", "border",
//       "green", "orange", "yellow", "purple", "red", "cyan"   optional, derived from the required four
//       "selection", "badge", "accentText"             optional: used while the accent is the theme's own, derived from the accent otherwise
//     },
//     "web": {                            // optional: tokens of the web pages (editor, discussion, terminal); derived from "native"
//       "t": {...}, "syn": {...}, "struct": {...}, "term": {...},   // allow-listed keys, "#RRGGBB" values
//       "chart": [8 colours], "mermaid": "tokens" | "builtin",
//       "vars", "ownAccentVars"           // exact CSS custom properties: built-in themes only (a user file with them is ignored)
//     }
//   }
//
// Whether a theme is dark follows from its background (`isDark`). Nothing in a file is CSS text: keys come from fixed lists and every
// value is parsed as a colour (the built-in `vars` as a colour, a shadow of colours or a number) and written back from the parsed value.

// MARK: - Problems

/// Why a theme file cannot be used; shown to the person, so it names the file's own words.
struct ThemeProblem: Error, Equatable, Sendable {
    let reason: String
}

// MARK: - Definition

struct ThemeDefinition: Equatable, Sendable {
    static let currentSchema = 1
    /// A user file larger than this is not read.
    static let maxFileSize = 65_536
    /// The least contrast of body text on every surface, and of the accent on the window background.
    static let textContrast = 4.5
    static let accentContrast = 3.0

    enum Source: Equatable, Sendable { case builtIn, user(file: String) }
    enum Picker: String, Sendable { case listed, whileActive }

    /// The colours native views draw with. Optional members are the ones a theme may pin; see the format above.
    struct Native: Equatable, Sendable {
        var bg, bgSidebar, bgInput, bgHover, bgActive, bgBanner: ThemeColor
        var text, textDim, textBright, border: ThemeColor
        var accent: ThemeColor
        var green, orange, yellow, purple, red, cyan: ThemeColor
        var selection, badge, accentText: ThemeColor?
    }

    /// What the web pages get. Every token group is complete (a file's own values win, derivation fills the rest), except `term`, whose
    /// background, foreground, cursor and selection follow the accent and are worked out by the page.
    struct Web: Equatable, Sendable {
        var t, syn, structure, term: [String: ThemeColor]
        /// Exact custom properties of a look that must stay value for value (the Classic themes), and the ones that follow the accent.
        var vars, ownAccentVars: [String: String]
        var chart: [ThemeColor]?
        var mermaidBuiltIn: Bool
    }

    let id: String
    let name: String
    let summary: String
    let order: Int
    let picker: Picker
    let source: Source
    let native: Native
    let web: Web
    /// The definition as the pages receive it: JSON with colours as lower-case `#rrggbb`.
    let webPayload: String

    /// What names and lists a theme, apart from its colours.
    struct Identity {
        let id: String
        let name: String
        let summary: String
        let order: Int
        let picker: Picker
        let source: Source
    }

    init(identity: Identity, native: Native, web: Web) {
        id = identity.id
        name = identity.name
        summary = identity.summary
        order = identity.order
        picker = identity.picker
        source = identity.source
        self.native = native
        self.web = web
        webPayload = Self.payload(id: identity.id, native: native, web: web)
    }

    var isDark: Bool { Self.isDark(background: native.bg) }

    /// Dark when white text reads better on the background than black text.
    static func isDark(background: ThemeColor) -> Bool { background.readableText.rgb == 0xFFFFFF }
}

// MARK: - The format

enum ThemeSchema {
    static let nativeRequired = ["bg", "bgSidebar", "text", "accent"]
    static let nativeDerived = ["bgInput", "bgHover", "bgActive", "bgBanner", "textDim", "textBright", "border",
                                "green", "orange", "yellow", "purple", "red", "cyan"]
    static let nativePinned = ["selection", "badge", "accentText"]
    static let nativeKeys = Set(nativeRequired + nativeDerived + nativePinned)

    /// The token groups of `web` and the keys each may carry.
    static let groups: [String: [String]] = [
        "t": ["tertiary", "textSecondary", "textTertiary", "border", "borderLight", "secondary", "danger", "success", "warning", "hover",
              "h2", "h3", "codeBg", "preBg", "preBorder", "preText"],
        "syn": ["comment", "punct", "property", "number", "string", "operator", "func", "keyword", "regex"],
        "struct": ["key", "string", "number", "boolean", "null", "bracket", "tag", "attrName", "attrValue", "comment", "count"],
        "term": ["background", "foreground", "cursor", "selectionBackground", "black", "red", "green", "yellow", "blue", "magenta", "cyan",
                 "white", "brightBlack", "brightRed", "brightGreen", "brightYellow", "brightBlue", "brightMagenta", "brightCyan", "brightWhite"],
    ]
    static let webKeys: Set<String> = ["t", "syn", "struct", "term", "chart", "mermaid", "vars", "ownAccentVars"]
    static let chartCount = 8
    static let topKeys: Set<String> = ["schema", "id", "name", "summary", "order", "picker", "native", "web"]
    static let maxNameLength = 40
    static let maxSummaryLength = 80

    static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) != nil && id.count <= 40
    }
}

// MARK: - CSS values of the exact custom properties

/// The only CSS text a theme file can carry (and only the bundled ones): a colour, a shadow made of lengths and a colour, or a number.
/// A value is accepted when it matches one of three fixed shapes and is written back normalised, never passed through as it came.
enum CSSValue {
    private static let number = #"-?\d+(?:\.\d+)?"#
    private static let hex = #"#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})"#
    private static let channels = #"\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*\d{1,3}\s*"#
    private static let alpha = #"\s*,\s*(?:0|1|0?\.\d+|1\.0+)\s*"#
    private static let colour = "(?:\(hex)|rgb\\(\(channels)\\)|rgba\\(\(channels)\(alpha)\\))"
    private static let length = "(?:0|-?\\d+(?:\\.\\d+)?px)"

    static func normalized(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard value.count <= 120 else { return nil }
        func matches(_ pattern: String) -> Bool { value.range(of: "^" + pattern + "$", options: .regularExpression) != nil }
        if matches(number) || matches(colour) { return value }
        if matches("\(length)(?: \(length)){1,3} \(colour)") { return value }
        return nil
    }
}

// MARK: - Colours

extension ThemeColor {
    /// `#rrggbb`, the form CSS and the pages use.
    var cssHex: String { hex.lowercased() }

    /// A colour from hue (degrees), saturation and lightness (0...1).
    static func hsl(hue: Double, saturation: Double, lightness: Double) -> ThemeColor {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = (1 - abs(2 * lightness - 1)) * saturation
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double)
        switch Int(h) {
        case 0: (r, g, b) = (c, x, 0)
        case 1: (r, g, b) = (x, c, 0)
        case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c)
        case 4: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        let m = lightness - c / 2
        func byte(_ value: Double) -> UInt32 { UInt32(((value + m) * 255).rounded()) }
        return ThemeColor(byte(r) << 16 | byte(g) << 8 | byte(b))
    }
}
