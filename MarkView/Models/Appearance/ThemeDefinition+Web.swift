import Foundation

// The complete set of web tokens of a theme, and the JSON the pages receive.

extension ThemeDefinition {
    // MARK: Derivation of the web tokens

    /// Every token group complete: a file's values win, the rest is worked out from the native colours.
    static func complete(_ explicit: ExplicitWeb, native n: Native) -> Web {
        let dark = isDark(background: n.bg)
        let surfaces = [n.bg, n.bgSidebar, n.bgInput, n.bgActive, n.bgBanner, n.bg.mixed(with: n.accent, fraction: dark ? 0.24 : 0.18)]
        func legible(_ colour: ThemeColor, extra: [ThemeColor] = []) -> ThemeColor {
            colour.adjusted(toContrast: textContrast, against: surfaces + extra)
        }
        func group(_ name: String, _ derived: [String: ThemeColor]) -> [String: ThemeColor] {
            derived.merging(explicit.groups[name] ?? [:]) { _, own in own }
        }
        let readableAccent = legible(n.accent)
        let preBg = dark ? n.bg.mixed(with: ThemeColor(0x000000), fraction: 0.3) : n.bg.mixed(with: n.text, fraction: 0.04)
        let codeBg = (explicit.groups["t"]?["codeBg"]) ?? n.bgInput
        let secondary = legible(n.textDim, extra: [codeBg, preBg])
        let tertiary = legible(n.textDim.mixed(with: n.bg, fraction: 0.25), extra: [codeBg, preBg])
        let cyan = legible(n.cyan, extra: [codeBg, preBg]), green = legible(n.green, extra: [codeBg, preBg])
        let orange = legible(n.orange, extra: [codeBg, preBg]), red = legible(n.red, extra: [codeBg, preBg])
        let yellow = legible(n.yellow, extra: [codeBg, preBg]), purple = legible(n.purple, extra: [codeBg, preBg])
        let accentOnCode = legible(n.accent, extra: [codeBg, preBg])
        let t = group("t", [
            "tertiary": n.bgInput, "textSecondary": secondary, "textTertiary": tertiary,
            "border": n.border, "borderLight": n.bg.mixed(with: n.border, fraction: 0.55),
            "secondary": cyan, "danger": red, "success": green, "warning": orange, "hover": n.bgActive,
            "h2": accentOnCode, "h3": purple, "codeBg": codeBg, "preBg": preBg, "preBorder": n.border, "preText": n.text,
        ])
        let syn = group("syn", [
            "comment": tertiary, "punct": legible(n.text.mixed(with: n.bg, fraction: 0.2), extra: [codeBg, preBg]), "property": red,
            "number": orange, "string": green, "operator": cyan, "func": accentOnCode, "keyword": purple, "regex": yellow,
        ])
        let structure = group("struct", [
            "key": accentOnCode, "string": green, "number": orange, "boolean": purple, "null": tertiary, "bracket": secondary,
            "tag": red, "attrName": yellow, "attrValue": green, "comment": tertiary, "count": tertiary,
        ])
        func brighter(_ colour: ThemeColor) -> ThemeColor {
            colour.mixed(with: dark ? ThemeColor(0xFFFFFF) : ThemeColor(0x000000), fraction: 0.22)
        }
        let ansi = [
            "black": dark ? n.bg.mixed(with: n.text, fraction: 0.25) : n.text, "red": red, "green": green, "yellow": yellow,
            "blue": readableAccent, "magenta": purple, "cyan": cyan, "white": dark ? n.text : n.textDim,
            "brightBlack": tertiary, "brightRed": brighter(red), "brightGreen": brighter(green), "brightYellow": brighter(yellow),
            "brightBlue": brighter(readableAccent), "brightMagenta": brighter(purple), "brightCyan": brighter(cyan),
            "brightWhite": dark ? n.textBright : n.textDim,
        ]
        // The colour that stands for the background itself (black on a dark theme, white on a light one) is not made to read on it.
        let blends = dark ? ["black"] : ["white", "brightWhite"]
        let term = group("term", Dictionary(uniqueKeysWithValues: ansi.map { key, colour in (key, blends.contains(key) ? colour : legible(colour)) }))
        return Web(t: t, syn: syn, structure: structure, term: term, vars: explicit.vars, ownAccentVars: explicit.ownAccentVars,
                   chart: explicit.chart, mermaidBuiltIn: explicit.mermaidBuiltIn)
    }

    // MARK: What the pages receive

    static func payload(id: String, native n: Native, web: Web) -> String {
        func strings(_ group: [String: ThemeColor]) -> [String: String] { group.mapValues { $0.cssHex } }
        var object: [String: Any] = [
            "id": id, "mode": isDark(background: n.bg) ? "dark" : "light",
            "base": ["bg": n.bg.cssHex, "panel": n.bgSidebar.cssHex, "text": n.text.cssHex, "accent": n.accent.cssHex],
            "t": strings(web.t), "syn": strings(web.syn), "struct": strings(web.structure), "term": strings(web.term),
            "mermaid": web.mermaidBuiltIn ? "builtin" : "tokens",
        ]
        if !web.vars.isEmpty { object["vars"] = web.vars }
        if !web.ownAccentVars.isEmpty { object["ownAccentVars"] = web.ownAccentVars }
        if let chart = web.chart { object["chart"] = chart.map(\.cssHex) }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
