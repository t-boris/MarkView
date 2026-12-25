import Foundation

/// What a piece of code touches, read from the calls and types written in its own lines. The order is the priority.
enum SourceEffects {
    enum Kind: Int, Codable, Sendable, CaseIterable {
        case screens, bridge, logic, data, outside, ai
    }

    private static let patterns: [(kind: Kind, pattern: NSRegularExpression?)] = ([
        (.ai, #"AIOperation|CLICompletion|ACPAssistant|ACPClient|AssistantProvider|\banthropic\b|\bopenai\b|generateContent|chat\.completions"#),
        (.outside, #"Subprocess\.|forkpty|posix_spawn|URLSession|URLRequest\(|NSWorkspace\.shared|HandleFunc|\bfetch\(|exec\.Command|child_process|subprocess\.|requests\.(get|post)|HttpClient|axios\b|new WebSocket|net\.Dial"#),
        (.data, #"FileManager\.|AtomicFile|\.write\(to|Data\(contentsOf|String\(contentsOf|sqlite3?_|UserDefaults|localStorage|indexedDB|os\.(ReadFile|WriteFile|Open|Create)\b|fs\.\w+\(|\bopen\([^)]*['"][rwab+]|\bSELECT\b.+\bFROM\b|\bINSERT INTO\b|\.(save|execute)\(|Repository\b"#),
        (.bridge, #"evaluateJavaScript|callAsyncJavaScript|JS\.call|mvBridge\.send|messageHandlers|WKScriptMessage|postMessage\("#),
        (.screens, #"some View\b|some Scene\b|NSView\b|NSViewRepresentable|NSWindow\b|NSAlert|NSMenu\b|NSOpenPanel|NSSavePanel|document\.(createElement|getElementById|querySelector)|\.innerHTML|classList\.|getContext\(|\.appendChild|addEventListener|@Composable|UIViewController|JFrame|<div\b|React\."#),
    ] as [(Kind, String)]).map { (kind: $0.0, pattern: OrganismRegex.compile($0.1)) }

    static func read(_ text: String) -> Kind {
        let range = NSRange(text.startIndex..., in: text)
        return patterns.first { $0.pattern?.firstMatch(in: text, range: range) != nil }?.kind ?? .logic
    }

    /// The effect of every callable of a file, by symbol id. `lines` keep their strings and lose their comments.
    static func read(lines: [String], symbols: [StaticSymbol]) -> [String: Kind] {
        var found: [String: Kind] = [:]
        for symbol in symbols where symbol.kind != .type {
            let first = max(1, symbol.startLine), last = min(lines.count, symbol.endLine)
            guard first <= last else { continue }
            let kind = read(lines[(first - 1)..<last].joined(separator: "\n"))
            if kind != .logic { found[symbol.id] = kind }
        }
        return found
    }
}
