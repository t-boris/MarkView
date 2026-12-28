import Foundation

/// What a piece of code touches, read from the calls and types written in its own lines. The order is the priority.
enum SourceEffects {
    /// `ai` is never read here from a word: `LivingResources` gives it to a block whose lines talk to a model.
    enum Kind: Int, Codable, Sendable, CaseIterable {
        case screens, bridge, logic, data, outside, ai
    }

    private static let patterns: [(kind: Kind, pattern: NSRegularExpression?)] = ([
        (.outside, #"Subprocess\.|forkpty|posix_spawn|URLSession|URLRequest\(|NSWorkspace\.shared|HandleFunc|\bfetch\(|exec\.Command|child_process|subprocess\.|requests\.(get|post)|HttpClient|axios\b|new WebSocket|net\.Dial"#),
        (.data, #"FileManager\.|AtomicFile|\.write\(to|Data\(contentsOf|String\(contentsOf|sqlite3?_|UserDefaults|localStorage|indexedDB|os\.(ReadFile|WriteFile|Open|Create)\b|fs\.\w+\(|\bopen\([^)]*['"][rwab+]|\bSELECT\b.+\bFROM\b|\bINSERT INTO\b|\.(save|execute)\(|Repository\b"#),
        (.bridge, #"evaluateJavaScript|callAsyncJavaScript|JS\.call|mvBridge\.send|messageHandlers|WKScriptMessage|postMessage\("#),
        (.screens, #"some View\b|some Scene\b|NSView\b|NSViewRepresentable|NSWindow\b|NSAlert|NSMenu\b|NSOpenPanel|NSSavePanel|document\.(createElement|getElementById|querySelector)|\.innerHTML|classList\.|getContext\(|\.appendChild|addEventListener|@Composable|UIViewController|JFrame|<div\b|React\."#),
    ] as [(Kind, String)]).map { (kind: $0.0, pattern: OrganismRegex.compile($0.1)) }

    /// A role a function plays for the whole program. Unlike `Kind`, a function may play several.
    struct Role: Codable, Equatable, Sendable {
        /// 0 sensory, 1 transport, 2 accumulating, 3 protective, 4 consciousness, 5 integration, 6 immune,
        /// 7 nervous, 8 memory, 9 rhythm, 10 muscle, 11 digestive, 12 excretory, 13 reproductive, 14 self-observation,
        /// 15 skeleton. `testedSystem` is added where the calls are known.
        let system: Int
        /// The word of the code that puts the function there.
        let sign: String
    }

    private static let roles: [NSRegularExpression?] = [
        #"some View\b|some Scene\b|NSView\b|NSWindow\b|NSAlert|NSMenu\b|NSOpenPanel|keyboardShortcut|onTapGesture|onDrop|addEventListener|document\.(createElement|getElementById|querySelector)|\.innerHTML|classList\.|UIViewController|<div\b|Button\("#,
        #"evaluateJavaScript|callAsyncJavaScript|JS\.call|mvBridge|messageHandlers|WKScriptMessage|postMessage|PrivateSocket|AsyncStream|\.enqueue\(|WebSocket|\bchan\b|net\.(Dial|Listen)"#,
        #"FileManager\.|AtomicFile|\.write\(to|Data\(contentsOf|String\(contentsOf|sqlite3?_|UserDefaults|localStorage|indexedDB|os\.(ReadFile|WriteFile)|fs\.\w+\(|\bSELECT\b.+\bFROM\b|\bINSERT INTO\b|NSCache|[Cc]ache\[|Repository\b"#,
        #"\b[Vv]alidat\w*|\b[Ss]aniti[sz]\w*|\b[Aa]uthori[sz]\w*|\b[Aa]uthenticat\w*|\b[Pp]ermission\w*|[Kk]eychain|[Ff]orbidden|\bthrow\b|\braise\b|NSLock|\.lock\(\)|[Mm]utex|[Rr]ate[Ll]imit\w*|\b[Ee]scape\w*"#,
        #"\b(decide|choose|schedule|prioriti[sz]e|classify|arbitrate|evaluatePolicy|should[A-Z]|next[A-Z])\w*\("#,
        #"Subprocess\.|forkpty|posix_spawn|URLSession|URLRequest\(|NSWorkspace\.shared|HandleFunc|\bfetch\(|exec\.Command|child_process|subprocess\.|requests\.(get|post)|HttpClient|axios\b|grpc\."#,
        #"\bcatch\b|\bexcept\b|\brescue\b|\brecover\(|\b[Rr]etry\w*|[Tt]imeout|[Ww]atchdog|\b[Rr]ollback\w*|\b[Rr]estart\w*|\b[Ff]allback\w*|\bonerror\b"#,
        #"NotificationCenter|addObserver|PassthroughSubject|objectWillChange|@Published|didSet|onChange\(|onReceive\(|\.sink\b|\.publish\(|\.subscribe\(|\.emit\(|addEventListener|delegate\??\."#,
        #"\bself\.\w+(\[[^\]]*\])? *[-+]?= |\bthis\.\w+ *= |\b\w*[Ss]tate(\.\w+)? *= |\bsetState\("#,
        #"\bTimer\b|scheduledTimer|Task\.sleep|asyncAfter|PollingScheduler|setTimeout|setInterval|requestAnimationFrame|time\.(Sleep|NewTicker|sleep)|Thread\.sleep|\bcron\w*"#,
        #"Task\.detached|with(Throwing)?TaskGroup|\basync let\b|DispatchQueue\.global|concurrentPerform|OperationQueue|\bgo func\b|Promise\.all|new Worker\(|multiprocessing|ThreadPool\w*"#,
        #"JSONDecoder|JSONSerialization|JSON\.parse|\.decode\(|NSRegularExpression|\b[Pp]arse\w*\(|\b[Tt]okeni[sz]\w*|json\.(loads|Unmarshal)|XMLParser|\.split\(separator|\b[Rr]eindex\w*"#,
        #"removeItem|\bdeinit\b|\.invalidate\(|\.cancel\(|terminate\(|SIGTERM|SIGKILL|\.close\(|removeAll\(|removeObserver|\.dispose\(|clear(Timeout|Interval)\(|DELETE FROM|DROP TABLE|\b[Mm]igrat\w*|[Cc]leanup|\b[Pp]rune\w*"#,
        #"xcodebuild|codesign|\bnotari[sz]\w*|\b[Ii]nstall(er|Update|App|ation)\w*|\b[Uu]pdater\b|checkForUpdates|\b[Ss]caffold\w*|\b[Dd]eploy\w*|[Gg]enerate(Code|Project|Files?)\b"#,
        #"AppLog|\bLogger\(|\blog(ger)?\.\w+\(|os_log|\bprint\(|console\.(log|warn|error)|NSLog|\b[Mm]etrics?\b|[Tt]elemetry|\b[Tt]race\w*|logging\.\w+\("#,
        #"@main\b|\bfunc main\(|\bdef main\(|\bregister\w*\(|\w*Registry\b|\w*Composition\b|\w*Factory\b|HandleFunc\("#,
    ].map { OrganismRegex.compile($0) }

    static let testedSystem = 16
    /// The system of what decides. A block that talks to a model belongs to it: `LivingResources` says which do.
    static let decidingSystem = 4

    static func roles(_ text: String) -> [Role] {
        let range = NSRange(text.startIndex..., in: text)
        return roles.enumerated().compactMap { system, pattern in
            guard let match = pattern?.firstMatch(in: text, range: range), let found = Range(match.range, in: text) else { return nil }
            return Role(system: system, sign: String(text[found].prefix(40)))
        }
    }

    /// What shows the layer of a whole file. Read from lines without strings and comments.
    private static let layers: [(role: String, pattern: NSRegularExpression?)] = ([
        ("presentation", #"some View\b|some Scene\b|NSView\b|NSViewRepresentable|NSViewController|NSWindow\b|NSAlert|NSMenu\b|NSOpenPanel|NSSavePanel|\bdocument\.(createElement|getElementById|querySelector|body|addEventListener)|\.innerHTML|\.textContent|classList\.|getContext\(|\.appendChild|addEventListener\(|@Composable|UIViewController|JFrame|React\."#),
        ("data", #"FileManager\.|AtomicFile|\.write\(to|Data\(contentsOf|String\(contentsOf|sqlite3?_|UserDefaults|localStorage|indexedDB|\bos\.(ReadFile|WriteFile|Open|Create)\b|\bfs\.\w+\(|Repository\b|SchemaVersionedStore|SQLiteMigration"#),
        ("integration", #"URLSession|URLRequest\(|NWConnection|NWListener|new WebSocket|\bfetch\(|net\.Dial|HandleFunc|HttpClient|axios\b|requests\.(get|post)|AIOperation|CLICompletion|ACPClient|evaluateJavaScript|callAsyncJavaScript|JS\.call|mvBridge\.send|messageHandlers|WKScriptMessage"#),
        ("infrastructure", #"Subprocess\.|forkpty|posix_spawn|\bProcess\(\)|exec\.Command|child_process|subprocess\.|DispatchSource\.|PollingScheduler"#),
    ] as [(String, String)]).map { (role: $0.0, pattern: OrganismRegex.compile($0.1)) }

    /// The layer most lines of a file show; on a tie the earlier entry.
    static func layer(lines: [String]) -> String? {
        var counts = [Int](repeating: 0, count: layers.count)
        for line in lines where !line.isEmpty {
            let range = NSRange(line.startIndex..., in: line)
            for (index, layer) in layers.enumerated() where layer.pattern?.firstMatch(in: line, range: range) != nil {
                counts[index] += 1
            }
        }
        guard let best = counts.max(), best > 0, let index = counts.firstIndex(of: best) else { return nil }
        return layers[index].role
    }

    static func read(_ text: String) -> Kind {
        let range = NSRange(text.startIndex..., in: text)
        return patterns.first { $0.pattern?.firstMatch(in: text, range: range) != nil }?.kind ?? .logic
    }

    private static let handed = OrganismRegex.compile(#"(?m)[(,:=]\s*(?:self\.|this\.|&)?([A-Za-z_]\w{2,})\s*(?=[,)]|$)"#)

    /// Callbacks: for every callable, the callables of the same file it hands over as values.
    static func callbacks(lines: [String], symbols: [StaticSymbol]) -> [String: [String]] {
        let callables = Dictionary(grouping: symbols.filter { $0.kind == .function || $0.kind == .method }, by: \.name)
        var result: [String: [String]] = [:]
        for symbol in symbols where symbol.kind != .type {
            let first = max(1, symbol.signatureEndLine + 1), last = min(lines.count, symbol.endLine)
            guard first <= last, let handed else { continue }
            let text = lines[(first - 1)..<last].joined(separator: "\n")
            var found: [String] = []
            for match in handed.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                for target in callables[String(text[range])] ?? [] where target.id != symbol.id && !found.contains(target.id) {
                    found.append(target.id)
                }
            }
            if !found.isEmpty { result[symbol.id] = found }
        }
        return result
    }

    /// The effect and the roles of every callable of a file, by symbol id. `lines` keep their strings and lose their comments.
    static func read(lines: [String], symbols: [StaticSymbol]) -> (effects: [String: Kind], roles: [String: [Role]]) {
        var effects: [String: Kind] = [:]
        var played: [String: [Role]] = [:]
        for symbol in symbols where symbol.kind != .type {
            let first = max(1, symbol.startLine), last = min(lines.count, symbol.endLine)
            guard first <= last else { continue }
            let text = lines[(first - 1)..<last].joined(separator: "\n")
            let kind = read(text)
            if kind != .logic { effects[symbol.id] = kind }
            let found = roles(text)
            if !found.isEmpty { played[symbol.id] = found }
        }
        return (effects, played)
    }
}
