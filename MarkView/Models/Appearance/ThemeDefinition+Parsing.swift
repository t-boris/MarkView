import Foundation

// What a theme file must satisfy to become a `ThemeDefinition`. The format is described in ThemeDefinition.swift.

extension ThemeDefinition {
    /// The theme a file holds. `id` is the file name without `.json`; a file whose own id differs is rejected, so a copy under another
    /// name is a mistake that is reported, not a second theme with a stale id. `allowsExactVars` is true for the bundled themes only.
    static func parse(_ data: Data, id: String, source: Source) -> Result<ThemeDefinition, ThemeProblem> {
        Result { try definition(data, id: id, source: source) }
            .mapError { $0 as? ThemeProblem ?? ThemeProblem(reason: $0.localizedDescription) }
    }

    private static func definition(_ data: Data, id: String, source: Source) throws -> ThemeDefinition {
        let root = try rootObject(data)
        let identity = try identity(root, id: id, source: source)
        guard let nativeObject = root["native"] as? [String: Any] else { throw ThemeProblem(reason: "\"native\" is missing") }
        let native = try parseNative(nativeObject)
        if let problem = contrastProblem(native) { throw problem }

        var explicit = ExplicitWeb()
        if let value = root["web"] {
            guard let object = value as? [String: Any] else { throw ThemeProblem(reason: "\"web\" must be an object") }
            explicit = try parseWeb(object, allowsExactVars: source == .builtIn)
        }
        return ThemeDefinition(identity: identity, native: native, web: complete(explicit, native: native))
    }

    /// The file as an object of a schema this app reads, with no key it does not know.
    private static func rootObject(_ data: Data) throws -> [String: Any] {
        guard data.count <= maxFileSize else { throw ThemeProblem(reason: "the file is larger than \(maxFileSize / 1024) KB") }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw ThemeProblem(reason: "the file is not a JSON object") }
        guard let schema = root["schema"] as? Int else { throw ThemeProblem(reason: "the file has no schema version") }
        if schema > currentSchema { throw ThemeProblem(reason: "schema \(schema) is newer than this app understands (\(currentSchema)); update MarkView") }
        guard schema == currentSchema else { throw ThemeProblem(reason: "schema \(schema) is not a known version") }
        if let unknown = root.keys.filter({ !ThemeSchema.topKeys.contains($0) }).sorted().first { throw ThemeProblem(reason: "unknown key \"\(unknown)\"") }
        return root
    }

    private static func identity(_ root: [String: Any], id: String, source: Source) throws -> Identity {
        guard let own = root["id"] as? String, ThemeSchema.isValidID(own) else {
            throw ThemeProblem(reason: "\"id\" must be lower-case letters, digits and hyphens")
        }
        guard own == id else { throw ThemeProblem(reason: "\"id\" is \"\(own)\" but the file is named \"\(id).json\"") }
        guard let name = (root["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              name.count <= ThemeSchema.maxNameLength, !name.contains(where: \.isNewline) else {
            throw ThemeProblem(reason: "\"name\" must be one line of 1 to \(ThemeSchema.maxNameLength) characters")
        }
        return Identity(id: id, name: name, summary: try summary(root), order: try order(root), picker: try picker(root), source: source)
    }

    private static func summary(_ root: [String: Any]) throws -> String {
        guard let value = root["summary"] else { return "" }
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), text.count <= ThemeSchema.maxSummaryLength,
              !text.contains(where: \.isNewline) else {
            throw ThemeProblem(reason: "\"summary\" must be one line of at most \(ThemeSchema.maxSummaryLength) characters")
        }
        return text
    }

    private static func order(_ root: [String: Any]) throws -> Int {
        guard let value = root["order"] else { return 1000 }
        guard let number = value as? Int, (0...10_000).contains(number) else { throw ThemeProblem(reason: "\"order\" must be a whole number from 0 to 10000") }
        return number
    }

    private static func picker(_ root: [String: Any]) throws -> Picker {
        guard let value = root["picker"] else { return .listed }
        guard let text = value as? String, let known = Picker(rawValue: text) else { throw ThemeProblem(reason: "\"picker\" must be \"listed\" or \"whileActive\"") }
        return known
    }

    // MARK: Native colours

    private static func colour(_ value: Any, _ path: String) throws -> ThemeColor {
        guard let text = value as? String, text.range(of: #"^#[0-9A-Fa-f]{6}$"#, options: .regularExpression) != nil,
              let colour = ThemeColor(hex: text) else {
            throw ThemeProblem(reason: "\(path) must be a colour written as #RRGGBB")
        }
        return colour
    }

    /// The four colours every theme file names; the rest of `Native` follows from them.
    private struct NativeBase {
        let bg, sidebar, text, accent: ThemeColor
    }

    private static func parseNative(_ object: [String: Any]) throws -> Native {
        if let unknown = object.keys.filter({ !ThemeSchema.nativeKeys.contains($0) }).sorted().first { throw ThemeProblem(reason: "unknown key \"\(unknown)\" in \"native\"") }
        var given: [String: ThemeColor] = [:]
        for key in object.keys.sorted() {
            given[key] = try colour(object[key] as Any, "\"native.\(key)\"")
        }
        func required(_ key: String) throws -> ThemeColor {
            guard let value = given[key] else { throw ThemeProblem(reason: "\"native.\(key)\" is missing") }
            return value
        }
        // In the order of `ThemeSchema.nativeRequired`: the first missing one is reported.
        let base = NativeBase(bg: try required("bg"), sidebar: try required("bgSidebar"), text: try required("text"), accent: try required("accent"))
        return derivedNative(base, given: given)
    }

    /// Every native colour: a file's own value wins, the rest is derived from the required four.
    private static func derivedNative(_ base: NativeBase, given: [String: ThemeColor]) -> Native {
        let bg = base.bg, text = base.text
        let dark = isDark(background: bg)
        let backgrounds = [bg, base.sidebar]

        /// A surface between the background and the text; it moves back towards the background while the text would not read on it.
        func surface(_ fraction: Double) -> ThemeColor {
            var amount = fraction
            var candidate = bg.mixed(with: text, fraction: amount)
            while amount > 0.01, ThemeColor.contrast(text, candidate) < textContrast {
                amount -= 0.02
                candidate = bg.mixed(with: text, fraction: max(amount, 0))
            }
            return candidate
        }
        func hue(_ degrees: Double) -> ThemeColor {
            ThemeColor.hsl(hue: degrees, saturation: dark ? 0.45 : 0.65, lightness: dark ? 0.68 : 0.30)
                .adjusted(toContrast: textContrast, against: backgrounds)
        }
        let dim = given["textDim"] ?? text.mixed(with: bg, fraction: 0.3).adjusted(toContrast: textContrast, against: backgrounds)
        return Native(
            bg: bg, bgSidebar: base.sidebar,
            bgInput: given["bgInput"] ?? surface(0.12), bgHover: given["bgHover"] ?? surface(0.07), bgActive: given["bgActive"] ?? surface(0.16),
            bgBanner: given["bgBanner"] ?? (dark ? bg.mixed(with: ThemeColor(0x000000), fraction: 0.18) : bg.mixed(with: text, fraction: 0.03)),
            text: text, textDim: dim, textBright: given["textBright"] ?? (dark ? ThemeColor(0xFFFFFF) : ThemeColor(0x000000)),
            border: given["border"] ?? bg.mixed(with: text, fraction: 0.22),
            accent: base.accent,
            green: given["green"] ?? hue(135), orange: given["orange"] ?? hue(28), yellow: given["yellow"] ?? hue(48),
            purple: given["purple"] ?? hue(285), red: given["red"] ?? hue(4), cyan: given["cyan"] ?? hue(188),
            selection: given["selection"], badge: given["badge"], accentText: given["accentText"])
    }

    /// The least a theme must meet to be usable: body text on every surface, and the accent on the window background.
    private static func contrastProblem(_ native: Native) -> ThemeProblem? {
        let surfaces: [(String, ThemeColor)] = [("bg", native.bg), ("bgSidebar", native.bgSidebar), ("bgInput", native.bgInput),
                                                ("bgHover", native.bgHover), ("bgActive", native.bgActive)]
        for (name, surface) in surfaces {
            for (label, colour) in [("text", native.text), ("textBright", native.textBright)] {
                let ratio = ThemeColor.contrast(colour, surface)
                if ratio < textContrast {
                    return ThemeProblem(reason: "\"\(label)\" on \"\(name)\" has contrast \(format(ratio)):1; at least \(format(textContrast)):1 is needed")
                }
            }
        }
        // A theme that pins its accent text opted out of the accent rule: it keeps a look value for value.
        if native.accentText == nil {
            for (name, surface) in [("bg", native.bg), ("bgSidebar", native.bgSidebar)] {
                let ratio = ThemeColor.contrast(native.accent, surface)
                if ratio < accentContrast {
                    return ThemeProblem(reason: "\"accent\" on \"\(name)\" has contrast \(format(ratio)):1; at least \(format(accentContrast)):1 is needed")
                }
            }
        }
        return nil
    }

    private static func format(_ value: Double) -> String { String(format: "%.1f", value) }

    // MARK: Web tokens as written

    struct ExplicitWeb {
        var groups: [String: [String: ThemeColor]] = [:]
        var vars: [String: String] = [:]
        var ownAccentVars: [String: String] = [:]
        var chart: [ThemeColor]?
        var mermaidBuiltIn = false
    }

    private static func parseWeb(_ object: [String: Any], allowsExactVars: Bool) throws -> ExplicitWeb {
        if let unknown = object.keys.filter({ !ThemeSchema.webKeys.contains($0) }).sorted().first { throw ThemeProblem(reason: "unknown key \"\(unknown)\" in \"web\"") }
        var result = ExplicitWeb()
        result.groups = try tokenGroups(object)
        result.chart = try chart(object)
        if let value = object["mermaid"] {
            guard let text = value as? String, text == "tokens" || text == "builtin" else { throw ThemeProblem(reason: "\"web.mermaid\" must be \"tokens\" or \"builtin\"") }
            result.mermaidBuiltIn = text == "builtin"
        }
        result.vars = try exactVars(object, "vars", allowed: allowsExactVars)
        result.ownAccentVars = try exactVars(object, "ownAccentVars", allowed: allowsExactVars)
        return result
    }

    private static func tokenGroups(_ object: [String: Any]) throws -> [String: [String: ThemeColor]] {
        var groups: [String: [String: ThemeColor]] = [:]
        for (group, allowed) in ThemeSchema.groups.sorted(by: { $0.key < $1.key }) {
            guard let value = object[group] else { continue }
            guard let tokens = value as? [String: Any] else { throw ThemeProblem(reason: "\"web.\(group)\" must be an object") }
            var parsed: [String: ThemeColor] = [:]
            for key in tokens.keys.sorted() {
                guard allowed.contains(key) else { throw ThemeProblem(reason: "unknown key \"\(key)\" in \"web.\(group)\"") }
                parsed[key] = try colour(tokens[key] as Any, "\"web.\(group).\(key)\"")
            }
            groups[group] = parsed
        }
        return groups
    }

    private static func chart(_ object: [String: Any]) throws -> [ThemeColor]? {
        guard let value = object["chart"] else { return nil }
        guard let list = value as? [Any], list.count == ThemeSchema.chartCount else {
            throw ThemeProblem(reason: "\"web.chart\" must list \(ThemeSchema.chartCount) colours")
        }
        return try list.enumerated().map { index, item in try colour(item, "\"web.chart[\(index)]\"") }
    }

    /// The exact custom properties under `key`, which only the themes that ship with the app may carry.
    private static func exactVars(_ object: [String: Any], _ key: String, allowed: Bool) throws -> [String: String] {
        guard let value = object[key] else { return [:] }
        guard allowed else { throw ThemeProblem(reason: "\"web.\(key)\" is only allowed in the themes that ship with the app") }
        guard let table = value as? [String: Any] else { throw ThemeProblem(reason: "\"web.\(key)\" must be an object") }
        var parsed: [String: String] = [:]
        for name in table.keys.sorted() {
            guard name.range(of: #"^--[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) != nil, name.count <= 48 else {
                throw ThemeProblem(reason: "\"web.\(key)\" has a property name that is not a CSS custom property: \(name)")
            }
            guard let text = table[name] as? String, let value = CSSValue.normalized(text) else {
                throw ThemeProblem(reason: "\"web.\(key).\(name)\" is not a colour, a shadow of colours or a number")
            }
            parsed[name] = value
        }
        return parsed
    }
}
