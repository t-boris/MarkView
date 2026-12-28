import Dispatch
import Foundation

/// How functions reach each other: calls, callbacks, and the carriers between processes.
extension LivingMap {
    /// Carriers in the order of a brick's `channels` bits; wires also use `callChannel` and `callbackChannel`.
    static let carriers: [OrganismTransportProtocol] = [.bridge, .httpRpc, .grpc, .messageBus, .storage, .ipcQueue]
    public static let callChannel = 6
    static let storageChannel = 4
    public static let callbackChannel = 7
    /// A name more functions than this share is a common word, not one end-to-end route.
    static let namedCrowd = 12

    private static let quoted = OrganismRegex.compile(#"["'`]([A-Za-z0-9_{}$*-]*[/.:][A-Za-z0-9_{}$*/.:-]*)["'`]"#)

    /// Reads what each block's own code does: its layer, the systems it serves and the carriers it speaks; wires
    /// blocks that name the same route, topic or table on one carrier. This is work for the Living view only, so it
    /// is done when the map is built and not while the code is indexed. `text` gives the source of a file of the map.
    public mutating func classify(_ index: SourceIndexSnapshot, text: @Sendable (String) -> String) {
        var read = Array(repeating: FileRead(), count: files.count)
        let paths = files
        read.withUnsafeMutableBufferPointer { buffer in
            // unchecked Sendable: each iteration writes only its own slot of the buffer.
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: paths.count) { number in
                let source = text(paths[number])
                let syntax = SourceFileSyntax(path: paths[number], text: source)
                let facts = SourceEffects.read(lines: syntax.codeLines, symbols: index.files[paths[number]]?.symbols ?? [])
                let raw = source.components(separatedBy: "\n")
                slots[number] = FileRead(lines: syntax.codeLines, raw: raw, prompts: LivingAI.prompts(raw), effects: facts.effects, roles: facts.roles,
                                     declared: Self.typeLines(raw))
            }
        }
        for number in units.indices where units[number].isClass {
            let file = read[units[number].file]
            if let line = file.declared[units[number].name] {
                units[number].doc = Self.comment(file.raw, above: line + 1)
            }
        }
        var constants: [String: LivingAI.Prompt] = [:]
        for file in read { for prompt in file.prompts where constants[prompt.name] == nil { constants[prompt.name] = prompt } }
        // Every block is read from its own lines alone, so they are read side by side and joined in their order.
        let shared = constants, sources = read, before = bricks, ids = symbolIDs
        var described = before.map { Described(brick: $0) }
        described.withUnsafeMutableBufferPointer { buffer in
            // unchecked Sendable: each iteration writes only its own slot of the buffer.
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: before.count) { number in
                let brick = before[number]
                slots[number] = Self.describe(brick, id: ids.indices.contains(number) ? ids[number] : nil,
                                              file: sources[brick.file], path: paths[brick.file], constants: shared)
            }
        }
        bricks = described.map(\.brick)
        var named: [String: [Int]] = [:]
        for (number, read) in described.enumerated() {
            for name in read.names {
                for bit in Self.carriers.indices where read.brick.channels & 1 << bit != 0 { named["\(bit) \(name)", default: []].append(number) }
            }
        }
        var seen = Set<[Int]>()
        for key in named.keys.sorted() {
            let members = named[key] ?? []
            // Only across classes: inside one, the name says nothing about a channel.
            guard members.count > 1, members.count <= Self.namedCrowd, let bit = Int(key.prefix(1)) else { continue }
            for (position, from) in members.enumerated() {
                for to in members.dropFirst(position + 1) where bricks[from].unit != bricks[to].unit && seen.insert([from, to, bit]).inserted {
                    wires.append(.init(from: from, to: to, channel: bit, name: String(key.dropFirst(2))))
                }
            }
        }
        wireSignals(described.map(\.signals))
        commands = Self.commandFiles(files, index: index, text: text)
    }

    /// What one file's source gives every block in it.
    private struct FileRead: Sendable {
        var lines: [String] = []
        var raw: [String] = []
        var prompts: [LivingAI.Prompt] = []
        var effects: [String: SourceEffects.Kind] = [:]
        var roles: [String: [SourceEffects.Role]] = [:]
        var declared: [String: Int] = [:]
    }

    /// A block with what its own lines say, the signals it sends or waits for and the names it quotes on a carrier.
    private struct Described: Sendable {
        var brick: Brick
        var signals = Set<LivingSignals.Signal>()
        var names = Set<String>()
    }

    private static func describe(_ read: Brick, id: String?, file: FileRead, path: String,
                                 constants: [String: LivingAI.Prompt]) -> Described {
        var brick = read
        if let id {
            let effect = file.effects[id] ?? .logic
            let roles = file.roles[id] ?? []
            let tested = brick.systems & 1 << SourceEffects.testedSystem
            let signs = roles.map(\.sign) + (tested != 0 ? brick.signs : [])
            brick = brick.with(kind: effect == .logic ? brick.kind : effect.rawValue,
                               systems: roles.reduce(tested) { $0 | 1 << $1.system }, signs: signs)
        }
        brick.signature = signature(file.raw, at: brick.line)
        brick.doc = comment(file.raw, above: brick.line)
        brick.branches = branches(file.lines, from: brick.line, to: brick.end)
        var found = Described(brick: brick)
        if brick.line >= 1, brick.line <= min(brick.end, file.raw.count) {
            let body = file.raw[(brick.line - 1)..<min(brick.end, file.raw.count)]
            // A decorator or an annotation stands above its declaration and names the route or topic it waits on.
            var head = brick.line - 1
            while head > 0, file.raw[head - 1].trimmingCharacters(in: .whitespaces).hasPrefix("@") { head -= 1 }
            found.signals = LivingSignals.read(file.raw[head..<body.endIndex])
            let touched = LivingResources.read(body)
            found.brick.touches = touched.reduce(0) { $0 | 1 << $1.resource }
            found.brick.touchSigns = touched.map(\.sign)
            if touched.contains(where: { $0.resource == LivingResources.ai }) {
                found.brick.aiSettings = LivingAI.settings(body)
                var own = LivingAI.prompts(Array(body))
                for word in Set(body.joined(separator: " ").split { !$0.isLetter && !$0.isNumber && $0 != "_" }).sorted() {
                    if let prompt = constants[String(word)], !own.contains(where: { $0.name == prompt.name }) { own.append(prompt) }
                }
                found.brick.prompts = Array(own.prefix(4))
            }
        }
        let first = max(1, brick.line), last = min(file.lines.count, brick.end)
        guard first <= last else { return found }
        let text = file.lines[(first - 1)..<last].joined(separator: "\n")
        let protocols = OrganismModuleSignals.protocolSignals(in: text, filePath: path)
        var mask = 0
        for (bit, carrier) in carriers.enumerated() where protocols[carrier, default: 0] > 0 { mask |= 1 << bit }
        guard mask != 0, let quoted else { return found }
        found.brick.channels = mask
        for match in quoted.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let name = String(text[range])
            if name.count >= 5 && name.count <= 80 && name.contains(where: \.isLetter) { found.names.insert(name) }
        }
        return found
    }

    /// The name follows the keyword in a lookahead, so `enum class Color` yields `Color` too.
    private static let typeDeclaration = try? NSRegularExpression(
        pattern: "\\b(?:class|struct|enum|actor|protocol|interface|trait|object|type)(?=\\s+([\\w.$]+))")

    /// The first line that declares each type name. Read once for the file: searching it again for every class of a
    /// large project took most of the time the map needed.
    private static func typeLines(_ lines: [String]) -> [String: Int] {
        var found: [String: Int] = [:]
        for (number, line) in lines.enumerated() {
            for match in typeDeclaration?.matches(in: line, range: NSRange(line.startIndex..., in: line)) ?? [] {
                guard let range = Range(match.range(at: 1), in: line) else { continue }
                // `class Outer.Inner` declares `Outer` as well.
                var name = line[range]
                while !name.isEmpty {
                    if found[String(name)] == nil { found[String(name)] = number }
                    guard let cut = name.lastIndex(where: { $0 == "." || $0 == "$" }) else { break }
                    name = name[..<cut]
                }
            }
        }
        return found
    }

    /// The declaration as written, up to where its body starts.
    static func signature(_ lines: [String], at line: Int) -> String {
        guard line >= 1, line <= lines.count else { return "" }
        var text = ""
        for index in (line - 1)..<min(lines.count, line + 3) {
            let part = lines[index].trimmingCharacters(in: .whitespaces)
            text += (text.isEmpty ? "" : " ") + part
            if part.contains("{") || part.hasSuffix(":") { break }
        }
        if let brace = text.firstIndex(of: "{") { text = String(text[..<brace]) }
        return String(text.trimmingCharacters(in: CharacterSet(charactersIn: " :")).prefix(160))
    }

    /// The comment lines written directly above a declaration, or the string that opens its body.
    static func comment(_ lines: [String], above line: Int) -> String {
        guard line >= 1, line <= lines.count else { return "" }
        var found: [String] = []
        var index = line - 2
        while index >= 0, found.count < 8 {
            let part = lines[index].trimmingCharacters(in: .whitespaces)
            if part.hasPrefix("@") { index -= 1; continue }
            guard part.hasPrefix("//") || part.hasPrefix("*") || part.hasPrefix("/*") || part.hasPrefix("#") else { break }
            found.insert(part.trimmingCharacters(in: CharacterSet(charactersIn: "/*# ")), at: 0)
            index -= 1
        }
        if found.allSatisfy(\.isEmpty), line < lines.count {
            let body = lines[line].trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("\"\"\"") { found = [body.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))] }
        }
        return String(found.filter { !$0.isEmpty && !$0.hasPrefix("MARK:") }.joined(separator: " ").prefix(240))
    }

    static func branches(_ lines: [String], from: Int, to: Int) -> Int {
        let first = max(0, from - 1), last = min(lines.count, to)
        guard first < last else { return 0 }
        return lines[first..<last].reduce(0) { total, line in
            total + line.split { !$0.isLetter && $0 != "&" && $0 != "|" }
                .reduce(0) { $0 + (decisions.contains(String($1)) ? 1 : 0) }
        }
    }

    private static let decisions: Set<String> = ["if", "for", "while", "case", "catch", "guard", "elif", "except", "when", "&&", "||"]
}

/// Names one side sends and another waits for. Read from the lines themselves, so it holds for any language.
public enum LivingSignals {
    public struct Signal: Hashable, Sendable {
        public let channel: Int
        public let name: String
        public let sends: Bool
        /// A `case "name":` waits for a name only if something sends it; on its own it is an ordinary switch.
        public var guessed = false
    }

    public static let http = 1, events = 8, hooks = 9

    private static let name = "(?:[\"'`]([\\w./:{}$*-]{3,80})[\"'`]|(?:\\b[A-Z]\\w*)?\\.([a-z]\\w{4,60})\\b)"
    private static func expression(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern) }

    private static let rules: [(channel: Int, sends: Bool, expression: NSRegularExpression)] = [
        (events, true, "\\b(?:post|emit|publish|dispatch(?:Event)?|broadcast|trigger|fire|raise|postMessage|send(?:Event|Message|Action)?)\\s*\\(\\s*(?:name:\\s*|new \\w*Event\\(\\s*)?" + name),
        (events, false, "\\b(?:on|once|addEventListener|subscribe|listen(?:er)?|consume|addObserver|observe|handle|publisher)\\s*\\(\\s*(?:self,[^)]*name:\\s*|for:\\s*|topic:\\s*)?" + name),
        (events, false, "@(?:EventListener|KafkaListener|RabbitListener|Subscribe|OnEvent|on_event)\\b[^\"']*[\"']([\\w./:-]{3,80})[\"']"),
        (hooks, true, "(?<![\\w])(on[A-Z]\\w{2,40})\\s*[?!]?(?:\\.call)?\\("),
        (hooks, false, "[.]\\s*(on[A-Z]\\w{2,40})\\s*=(?!=)"),
        (hooks, false, "(?<![\\w.])(on[A-Z]\\w{2,40})\\s*:\\s*(?:\\{|\\(|async|this\\.|self\\.)"),
        // A request names its path, after an optional method and base address; a file URL is not one.
        (http, true, "\\b(?:fetch|axios(?:\\.\\w+)?|requests\\.\\w+|httpx\\.\\w+|http\\.(?:Get|Post|NewRequest)\\w*|URL(?!\\((?:fileURLWithPath|filePath))|URLRequest|got(?=\\()|ajax)\\b[^\"'`\\n]*(?:[\"'`](?:GET|POST|PUT|PATCH|DELETE)[\"'`][^\"'`\\n]*)?[\"'`](?:https?://[^/\"'`]+|\\$?\\{[^}\"'`]*\\})?(/[\\w./:{}$-]{2,80})"),
        (http, false, "\\b(?:app|router|server|mux)\\s*\\.\\s*(?:get|post|put|patch|delete|route|use|HandleFunc|Handle|GET|POST|PUT|DELETE)\\s*\\(\\s*[\"'`](/[\\w./:{}<>-]{1,80})"),
        // `api` and `r` are as often a client as a router: a route has a handler after its path.
        (http, false, "\\b(?:api|r)\\s*\\.\\s*(?:get|post|put|patch|delete|route|use|HandleFunc|Handle|GET|POST|PUT|DELETE)\\s*\\(\\s*[\"'`](/[\\w./:{}<>-]{1,80})[\"'`]\\s*,"),
        (http, false, "@(?:\\w+\\.)?(?:route|get|post|put|patch|delete|Get|Post|Put|Patch|Delete|Request)(?:Mapping)?\\s*\\(\\s*(?:value\\s*=\\s*)?[\"'`](/[\\w./:{}<>-]{1,80})")
    ].compactMap { rule in expression(rule.2).map { (rule.0, rule.1, $0) } }

    private static let switchCase = expression("(?:^|\\s)case\\s+[\"']([a-z]\\w{4,60})[\"']\\s*(?::|,)")
    /// Only these words may stand before a method's own name in a declaration.
    private static let methodWords: Set<String> = ["public", "private", "protected", "static", "async", "override"]
    /// View modifiers of SwiftUI: they are written like a hook call and send nothing.
    private static let modifiers: Set<String> = ["onAppear", "onDisappear", "onChange", "onReceive", "onTapGesture", "onHover", "onSubmit",
        "onDrag", "onDrop", "onDelete", "onMove", "onPreferenceChange", "onExitCommand", "onLongPressGesture", "onKeyPress",
        "onContinuousHover", "onOpenURL", "onCommand", "onCopyCommand"]

    /// Names every program has, which say nothing about who talks to whom.
    private static let common: Set<String> = ["click", "change", "input", "submit", "error", "message", "close", "open",
        "load", "keydown", "keyup", "mouseup", "mousedown", "mousemove", "scroll", "resize", "focus", "blur", "data", "utf-8", "none"]

    public static func read(_ lines: some Sequence<String>) -> Set<Signal> {
        var found = Set<Signal>()
        var cases = Set<String>()
        for line in lines where line.utf8.count < 600 {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("#") || trimmed.hasPrefix("func ") { continue }
            let range = NSRange(line.startIndex..., in: line)
            for rule in rules {
                for match in rule.expression.matches(in: line, range: range) {
                    for group in 1..<match.numberOfRanges {
                        guard let span = Range(match.range(at: group), in: line) else { continue }
                        var name = String(line[span])
                        if rule.channel == http {
                            name = name.replacingOccurrences(of: "\\$?\\{[^}]*\\}|:\\w+|<[^>]*>", with: "*", options: .regularExpression)
                        }
                        // A path or an address handed to `post` or `send` is a request, not the name of an event.
                        if rule.channel == events && (name.hasPrefix("/") || name.contains("://")) { continue }
                        if rule.channel == hooks && rule.sends && (modifiers.contains(name) || declares(line, before: span)) { continue }
                        if !common.contains(name) { found.insert(.init(channel: rule.channel, name: name, sends: rule.sends)) }
                    }
                }
            }
            if let match = switchCase?.firstMatch(in: line, range: range), let span = Range(match.range(at: 1), in: line) {
                cases.insert(String(line[span]))
            }
        }
        for name in cases where !common.contains(name) && !found.contains(.init(channel: events, name: name, sends: false)) {
            found.insert(.init(channel: events, name: name, sends: false, guessed: true))
        }
        return found
    }

    /// `function onPick(`, or `onPick(item) {` at the head of a line, as a method is written.
    private static func declares(_ line: String, before span: Range<String.Index>) -> Bool {
        let words = line[..<span.lowerBound].split(whereSeparator: \.isWhitespace).map(String.init)
        if let last = words.last, ["func", "function", "def", "fun", "fn"].contains(last) { return true }
        return words.allSatisfy(methodWords.contains) && line.trimmingCharacters(in: .whitespaces).hasSuffix("{")
    }
}

extension LivingMap {
    /// The files that really run: a shell script, a file with a shebang or a program entry, and a script a package
    /// manifest above it names. A schema is never one, wherever it lies.
    private static func commandFiles(_ files: [String], index: SourceIndexSnapshot, text: (String) -> String) -> [Int] {
        var scripts: [String: String] = [:]
        func declared(_ folder: String) -> String {
            if let known = scripts[folder] { return known }
            let manifest = text(folder.isEmpty ? "package.json" : folder + "/package.json")
            let value = (try? JSONSerialization.jsonObject(with: Data(manifest.utf8))) as? [String: Any]
            let lines = ((value?["scripts"] as? [String: Any])?.values.compactMap { $0 as? String } ?? []).joined(separator: "\n")
            scripts[folder] = lines
            return lines
        }
        func named(_ path: String) -> Bool {
            var folder = (path as NSString).deletingLastPathComponent
            while true {
                let relative = folder.isEmpty ? path : String(path.dropFirst(folder.count + 1))
                let words = declared(folder).split { $0.isWhitespace || "\"';&|=".contains($0) }
                if words.contains(where: { $0 == relative || $0 == "./" + relative }) { return true }
                if folder.isEmpty { return false }
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        return files.indices.filter { number in
            let path = files[number]
            guard !SourceSQL.isSQL(path) else { return false }
            return ["sh", "bash", "zsh", "ps1"].contains((path as NSString).pathExtension.lowercased())
                || index.files[path]?.isProgramEntry == true || named(path) || text(path).hasPrefix("#!")
        }
    }

    /// Wires the block that sends a name to each block that waits for it, in another class.
    mutating func wireSignals(_ signals: [Set<LivingSignals.Signal>]) {
        struct Key: Hashable { let channel: Int; let name: String }
        var senders: [Key: [Int]] = [:], receivers: [Key: [Int]] = [:]
        for (number, own) in signals.enumerated() {
            for signal in own {
                let key = Key(channel: signal.channel, name: signal.name)
                if signal.sends { senders[key, default: []].append(number) } else { receivers[key, default: []].append(number) }
            }
        }
        for (number, own) in signals.enumerated() {
            bricks[number].signals = own.filter { !$0.guessed || senders[Key(channel: $0.channel, name: $0.name)] != nil }
                .sorted { ($0.channel, $0.name) < ($1.channel, $1.name) }
                .map { .init(channel: $0.channel, name: $0.name, sends: $0.sends) }
        }
        for (key, from) in senders.sorted(by: { ($0.key.channel, $0.key.name) < ($1.key.channel, $1.key.name) }) {
            guard let to = receivers[key], from.count <= Self.namedCrowd, to.count <= Self.namedCrowd else { continue }
            for a in from {
                for b in to where bricks[a].unit != bricks[b].unit {
                    wires.append(.init(from: a, to: b, channel: key.channel, name: key.name))
                    reach.append(.init(from: a, to: b, count: 1))
                    for number in [a, b] where bricks[number].kind == Self.unlinkedKind {
                        bricks[number] = bricks[number].with(kind: SourceEffects.Kind.logic.rawValue)
                    }
                }
            }
        }
    }
}

/// The stores and guards a block's own lines touch, with the word that says so.
public enum LivingResources {
    public static let database = 0, cache = 1, security = 2, ai = 3
    /// The code writes a file or a folder: what it keeps on the disk of the place it runs on. Reading one is not keeping.
    public static let files = 4

    private static let rules: [NSRegularExpression?] = [
        "(\\b(?:SELECT\\s[^\"'`]{1,80}?\\sFROM|INSERT\\s+(?:OR\\s+\\w+\\s+)?INTO|UPDATE\\s+\\w+\\s+SET|DELETE\\s+FROM|CREATE\\s+TABLE(?:\\s+IF\\s+NOT\\s+EXISTS)?)\\s*\\w*)|\\b(sqlite3(?:_\\w+|\\.connect)?|SQLite\\w*|SemanticDatabase|NSManagedObject\\w*|NSFetchRequest|sqlalchemy|SQLAlchemy|psycopg\\w*|asyncpg|pymongo|mongo(?:db|ose)?|prisma|gorm|knex|sequelize|createQueryBuilder|executeQuery|jdbc\\w*|database)\\b|\\b(?:cursor\\.execute\\w*|session\\.(?:query|commit)|\\w+\\.objects\\.(?:get|filter|create|all)|db\\.(?:query|execute|exec|collection|Query|Exec))\\b",
        "\\b(\\w*(?:[Cc]ache|CACHE)\\w*|[Rr]edis\\w*|[Mm]emcache\\w*|NSCache|lru_cache|memoiz\\w+|localStorage|sessionStorage)\\b",
        "\\b(\\w*(?:[Aa]uthori[sz]|[Aa]uthenticat|[Pp]assword|[Ss]ecret|[Ee]ncrypt|[Dd]ecrypt|[Ss]aniti[sz]|[Pp]ermission|[Kk]eychain|[Cc]redential)\\w*|(?:access|refresh|auth|bearer|csrf|session|id)_?[Tt]oken(?!ize)\\w*|api_?[Kk]ey\\w*|passwd|login_required|verify_?\\w*(?:[Tt]oken|[Ss]ignature)|escape_?(?:[Hh]tml|HTML)|SecItem\\w+|DOMPurify|bcrypt|hmac|HMAC|jwt|JWT|csrf|CSRF|sandbox\\w*)\\b",
        // "llm" only as a word or a part of a name: `fillMode` and `allMatches` are not about a model.
        "(?i)\\b(\\w*(?:openai|anthropic|claude|gemini|ollama|mistral|litellm|langchain)\\w*|codex\\w*|(?-i:[Ll]{2}[Mm](?![a-z])\\w*|\\w*(?:LLM|Llm|_llm)\\w*)|\\w*chat\\.?completions?\\w*|messages\\.create|responses\\.create|generateContent|AIOperation|CLICompletion\\w*|system_?prompt\\w*|embeddings?|mcp\\w*)\\b",
        // Writing a file or a folder; a line that only reads one keeps nothing.
        "(AtomicFile\\.\\w+|\\.write\\(to(?:File)?:|FileManager\\.default\\.(?:createFile|createDirectory|copyItem|moveItem|removeItem|replaceItem)\\w*"
            + "|\\bfs(?:\\.promises|Promises)?\\.(?:write|append|mkdir|mkdtemp|rm|unlink|rename|copy|cp|createWriteStream)\\w*"
            + "|\\b(?:writeFile|appendFile|mkdtemp|createWriteStream)(?:Sync)?(?=\\()|\\b(?:os|ioutil)\\.(?:WriteFile|Create|MkdirAll|Mkdir|Rename)\\b"
            + "|\\bopen\\([^)\\n]{0,80}['\"][wax]b?\\+?['\"]|\\.write_(?:text|bytes)(?=\\()|\\bshutil\\.(?:copy|move)\\w*|\\bFiles\\.(?:write|copy|move|createDirector)\\w*)",
    ].map { try? NSRegularExpression(pattern: $0) }

    public static func read(_ lines: some Sequence<String>) -> [(resource: Int, sign: String)] {
        var signs: [Int: String] = [:]
        for line in lines where line.utf8.count < 600 {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("#") { continue }
            let range = NSRange(line.startIndex..., in: line)
            for (resource, rule) in rules.enumerated() where signs[resource] == nil {
                guard let match = rule?.firstMatch(in: line, range: range), let span = Range(match.range, in: line) else { continue }
                signs[resource] = String(line[span].prefix(60))
            }
        }
        return signs.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}

/// What a call to a model is made of, as written in the code: the model, its settings and the prompts.
public enum LivingAI {
    public struct Prompt: Codable, Equatable, Sendable {
        public let name: String
        public let text: String
    }

    private static func expression(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern) }
    private static let setting = expression(
        "\\b(model|modelName|model_name|model_id|effort|reasoning_effort|temperature|max_?[Tt]okens|top_p|timeout|label|tools|allowedTools|jsonSchema|response_format)\\b\\s*[\"']?\\s*[:=](?!=)\\s*([^,\\n){}]{1,70})")
    /// A name that holds a prompt, and the string it starts with on the same line.
    private static let named = expression("(?i)\\b(\\w*(?:prompt|instructions?|system)\\w*)\\b[^=:\"'`\\n]{0,40}[:=]\\s*(\"\"\"|`|\"|')")

    /// Every prompt written under a name, anywhere in the file: a long one is often kept apart from the call that sends it.
    public static func prompts(_ lines: [String]) -> [Prompt] {
        var found: [Prompt] = []
        for (number, line) in lines.enumerated() where line.utf8.count < 2000 {
            guard let match = named?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let name = Range(match.range(at: 1), in: line), let quote = Range(match.range(at: 2), in: line) else { continue }
            let mark = String(line[quote])
            var text = String(line[quote.upperBound...])
            if let end = text.range(of: mark) {
                text = String(text[..<end.lowerBound])
            } else if mark == "\"\"\"" || mark == "`" {
                for next in lines.dropFirst(number + 1).prefix(120) {
                    if let end = next.range(of: mark) { text += "\n" + next[..<end.lowerBound]; break }
                    text += "\n" + next
                }
            }
            text = text.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\\")) }.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count >= 24 { found.append(.init(name: String(line[name]), text: String(text.prefix(2400)))) }
        }
        return found
    }

    public static func settings(_ lines: some Sequence<String>) -> [String] {
        var found: [String] = []
        for line in lines where line.utf8.count < 600 {
            let range = NSRange(line.startIndex..., in: line)
            for match in setting?.matches(in: line, range: range) ?? [] {
                guard let key = Range(match.range(at: 1), in: line), let value = Range(match.range(at: 2), in: line) else { continue }
                let text = line[value].trimmingCharacters(in: CharacterSet(charactersIn: " ;\t"))
                let item = line[key] + ": " + text
                if !text.isEmpty, !found.contains(item), found.count < 12 { found.append(item) }
            }
        }
        return found
    }
}
